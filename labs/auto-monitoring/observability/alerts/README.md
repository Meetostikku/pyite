# Alerts with Prometheus and Alertmanager

## Introduction

**What alerting is for.** A dashboard only helps someone who is looking at it. Alerting turns the
watching over to the machines: Prometheus checks rules against what it collects and decides that
something is wrong, and a separate program, Alertmanager, decides who hears about it, once, and by
which route. This lab builds both halves and tests them with a real routing outage.

**Where it came from.** The `auto-observability-primer` lesson tells the story of Prometheus and of
Borgmon, the Google system behind much of its design. The split between deciding and delivering, and the name Alertmanager, have a precedent at Google. Its Site Reliability Engineering (SRE) book describes Borgmon, the internal monitoring system whose design influenced Prometheus, sending its alerts to a centrally run service known as the Alertmanager. That service routed each notification to the right destination, could inhibit some alerts while others were active, and deduplicated the same alert arriving with the same labels from several Borgmon ([SRE book ch. 10](https://sre.google/sre-book/practical-alerting/)).

**Where this lab fits.** This is the fifth and last lab of the Observability with Prometheus and
Grafana series. It watches the Border Gateway Protocol (BGP) metrics your exporter from
`auto-observability-exporter` publishes, on the stack from `auto-observability-stack`. After it,
`auto-observability-scale` asks what changes when one Prometheus and one Alertmanager aren't enough.

## Before you start

- `auto-observability-exporter`: the `frr_bgp_peer_up` metric these alerts watch, and the counter of session drops beside it.
- From the labs before it: writing a query in the Prometheus Query Language (PromQL), and loading a rules file into a running Prometheus.
- `bgp-ebgp-fundamentals-fsm-session` (optional): Border Gateway Protocol (BGP) states and the NOTIFICATION message.

## Scenario

The stack on `monitor` collects interface traffic from all three FRRouting (FRR) routers and `r1`'s BGP session state from your exporter, and Grafana shows it (labs 1 to 4). A dashboard only helps someone who is looking at it. In this lab Prometheus watches for you: you write alerting rules, run Alertmanager to deliver them to a pager, then break `r3`'s BGP session to `r1`, follow the alert from **pending** to **firing**, repair it, and see it **resolve**.

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| `monitor` | Prometheus `:9090`, Alertmanager `:9093`, `pager` `:9099` (all on `127.0.0.1`), Grafana | — | `eth1` `192.168.1.10/24` → `r1` |
| `r1` | FRR; `node_exporter` `:9100`, `frr_metrics.py` `:9500`; internal BGP (iBGP) to `r2` and `r3` | `10.255.0.1/32` | `eth1` → `r2`; `eth2` → `r3`; `eth3` → `monitor` |
| `r2` | FRR; `node_exporter` `:9100` | `10.255.0.2/32` | `eth1` → `r1`; `eth2` → `r3` |
| `r3` | FRR; `node_exporter` `:9100`; the router you break | `10.255.0.3/32` | `eth1` → `r1`; `eth2` → `r2` |

`pager` is a stand-in for a paging service such as an on-call phone app: a 15-line Python web server that appends every message Alertmanager sends it to `/var/log/pager.jsonl`, one JavaScript Object Notation (JSON) object per line.

## Concepts for this lab

### Who does what

Alerting is split in two, on purpose:

- **Prometheus decides *whether*.** An **alerting rule** is a PromQL expression evaluated every `evaluation_interval`. Every series it returns is an active alert, with that series' labels. An empty result means all is well.
- **Alertmanager decides *who, how and how often*.** It receives alerts, through its Application Programming Interface (API), from any number of Prometheus servers, **groups** related ones into one message, **routes** them to receivers (email, chat, or a webhook, a web address it posts the message to), suppresses duplicates, and holds **silences** for planned work.

Keeping the decision next to the data and the delivery in one shared place means ten Prometheus servers don't page you ten times for one outage, and silencing a maintenance window happens in one place instead of ten. It also matches Prometheus's alerting philosophy: keep alerting rules simple and page on user-visible symptoms (such as a lost BGP session) rather than noisy low-level causes, then use Grafana dashboards to pinpoint why it happened ([Prometheus: alerting best practices](https://prometheus.io/docs/practices/alerting/)).

```mermaid
flowchart LR
  P["Prometheus<br/>rules every 5 s"] -->|"POST /api/v2/alerts"| A["Alertmanager<br/>group, route"]
  A -->|"webhook JSON"| W["pager<br/>/var/log/pager.jsonl"]
```

### The alert lifecycle and `for:`

A naive alerting system would send a page the instant a query became true and clear it the instant it turned false. On a real network, a brief packet drop or a two-second routing reset would wake someone up in the middle of the night for a problem that already healed itself. Prometheus instead walks an alert through states, and the effect of the pending state is that an alert must stay true for the whole for duration before anything is sent:

```mermaid
stateDiagram-v2
  [*] --> inactive
  inactive --> pending: expression returns the series
  pending --> inactive: series gone before the for time ends
  pending --> firing: still there after the for time
  firing --> inactive: series gone (resolved)
```

Each state answers a different operational question:

- **inactive**: the expression returns nothing for this series.
- **pending**: it does, but for less than the rule's `for:` duration. Nothing is sent.
- **firing**: it has for at least `for:`. Prometheus sends the alert to Alertmanager, and keeps re-sending it while it fires.
- **resolved**: the expression stops returning the series. Prometheus tells Alertmanager, which sends a "resolved" message if the receiver asked for one (`send_resolved`).

`for:` is the defense against **flapping**: a condition that comes and goes within seconds. A BGP session that resets once and recovers in 10 seconds is worth a graph, not a phone call at 3 a.m. Without `for:`, every blip pages someone, and people soon learn to ignore the pager, which is worse than no pager.

Google's Site Reliability Engineering (SRE) book reports the same problem with Borgmon, Google's internal monitoring system: alerts can "flap", so Borgmon's rules allow a minimum duration the condition must hold before the alert is sent, typically at least two rule evaluation cycles so that one missed collection can't cause a false alert ([SRE book ch. 10](https://sre.google/sre-book/practical-alerting/)).

The price is delay: with `for: 20s` you hear about a real outage at least 20 seconds late. A flapping link that never stays down for 20 seconds never fires at all, so you catch it with a different rule: count the drops (`increase(frr_bgp_peer_drops_total[10m]) > 2`).

Once an alert is already firing, Prometheus also supports a mirror timer called keep firing for, which holds an alert in the firing state for a set duration after the condition clears so a metric hovering right around a threshold does not generate repeated resolved and firing pages ([Prometheus: alerting rules](https://prometheus.io/docs/prometheus/latest/configuration/alerting_rules/)).

### Grouping and timing in Alertmanager

When a core router loses power or an upstream fiber cuts, dozens of BGP sessions and interfaces fail within seconds. Without grouping, Alertmanager would fire a separate page for every single series, burying the on-call engineer in notifications during the exact moment they need to think clearly. Four routing settings control how Alertmanager bundles alerts and paces notifications, trading a few seconds of wait time for calm:

| Setting | Value | Meaning |
|---|---|---|
| `group_by` | `[alertname, router]` | alerts with the same name on the same router travel in one message |
| `group_wait` | `5s` | wait this long after a new group's first alert, so its siblings join the first message |
| `group_interval` | `30s` | wait at least this long before telling a group about changes |
| `repeat_interval` | `4h` | resend an unchanged firing group this often |

If `r1` lost all its sessions at once, `group_by` would deliver one message listing both peers, not two. Setting group wait to zero would eliminate that 5-second delay at the cost of splitting simultaneous failures into separate pages, while setting group interval too high would delay the resolved message you will observe in Part 3 ([Alertmanager: configuration](https://prometheus.io/docs/alerting/latest/configuration/)).

### The three rules

| Alert | Expression | `for:` | Watches |
|---|---|---|---|
| `BGPPeerDown` | `frr_bgp_peer_up == 0` | `20s` | a session that is not `Established` (lab 3's metric) |
| `InterfaceErrors` | `increase(node_network_receive_errs_total[2m]) > 0` | `1m` | frames the interface received but rejected (bad checksum, wrong length) |
| `TargetDown` | `up == 0` | `30s` | Prometheus can't scrape a target, so every other rule for it is blind |

`== 0` is a filter, not a test: it returns only the series whose value is 0, so the alert carries the `peer` label of exactly the session that is down. `InterfaceErrors` will stay quiet here: virtual Ethernet pairs between containers don't corrupt frames. On real optics, a rising error count is often the first sign of a dirty connector.

## Part 1 — Rules and Alertmanager

**Predict:** once the rules are loaded and nothing is broken, which state will each of the three alerts be in?

**Task 1.** On `monitor`, write the alerting rules and Alertmanager's route, start the pager and Alertmanager, point Prometheus at Alertmanager with an `alerting:` section, and reload Prometheus.

```bash on:monitor
cat > /etc/prometheus/rules/alerts.yml <<'YML'
groups:
  - name: alerts
    interval: 5s
    rules:
      - alert: BGPPeerDown
        expr: frr_bgp_peer_up == 0
        for: 20s
        labels: {severity: critical}
        annotations:
          summary: "{{ $labels.router }} has no BGP session to {{ $labels.peer }}"
      - alert: InterfaceErrors
        expr: increase(node_network_receive_errs_total[2m]) > 0
        for: 1m
        labels: {severity: warning}
        annotations:
          summary: "{{ $labels.router }} {{ $labels.device }} is receiving errored frames"
      - alert: TargetDown
        expr: up == 0
        for: 30s
        labels: {severity: warning}
        annotations:
          summary: "Prometheus cannot scrape {{ $labels.instance }} (job {{ $labels.job }})"
YML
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
      - url: http://127.0.0.1:9099/
        send_resolved: true
YML
cat > /etc/prometheus/prometheus.yml <<'YML'
global:
  scrape_interval: 5s
  evaluation_interval: 5s
alerting:
  alertmanagers:
    - static_configs:
        - targets: ['127.0.0.1:9093']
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
pgrep -f "python3 /usr/local/bin/pager" >/dev/null || nohup /usr/local/bin/pager >/dev/null 2>&1 &
if pgrep -x alertmanager >/dev/null; then pkill -HUP -x alertmanager; else
  alertmanager --config.file=/etc/alertmanager/alertmanager.yml --storage.path=/var/lib/alertmanager \
    --web.listen-address=127.0.0.1:9093 --cluster.listen-address= >/var/log/alertmanager.log 2>&1 &
fi
pkill -HUP -x prometheus
sleep 12
curl -s 'http://127.0.0.1:9090/api/v1/rules?type=alert' | jq -r '.data.groups[].rules[] | "\(.name)  \(.state)  \(.health)"'
curl -s http://127.0.0.1:9090/api/v1/alertmanagers | jq -c .data
```

```text
BGPPeerDown  inactive  ok
InterfaceErrors  inactive  ok
TargetDown  inactive  ok
{"activeAlertmanagers":[{"url":"http://127.0.0.1:9093/api/v2/alerts"}],"droppedAlertmanagers":[]}
```

`promtool check rules /etc/prometheus/rules/alerts.yml` and `amtool check-config /etc/alertmanager/alertmanager.yml` check both files before you load them.

```show
title: The alerting pipeline, waiting
text: "Every 5 s the rule group runs each expression on the latest samples. While every series is healthy the results are empty, and nothing is sent."
simplifies: "Each rule's labels and annotations are left out; the expressions are shortened where marked …."
scene:
  type: lanes
  from: "auto-observability-alerts, throwaway run after Task 1 (Prometheus 2.52.0): /api/v1/rules, amtool"
  lanes: [{bgp: "BGP peer down"}, {errs: "interface errors"}, {down: "target down"}]
  slots: [{expr: "query (expr)"}, {res: result now}, {for: "wait (for:)"}, {state: state}, {am: Alertmanager}]
simulate:
  - caption: "The group alerts runs every 5 s. Three rules, BGPPeerDown, InterfaceErrors and TargetDown. Each is one query (a PromQL expression) that returns the series that are in trouble."
    pins: {now: expr}
    mark: {bgp.expr: {text: frr_bgp_peer_up == 0, tone: info}, errs.expr: {text: "increase(…errs[2m]) > 0", tone: info}, down.expr: {text: up == 0, tone: info}}
  - caption: "r1's exporter reports frr_bgp_peer_up 1 for both peers, no interface counts errored frames, and every target is up. All three results are empty."
    pins: {now: res}
    mark: {bgp.res: {text: empty, tone: ok}, errs.res: {text: empty, tone: ok}, down.res: {text: empty, tone: ok}}
  - caption: "for: is how long a result must stay non-empty, a wait, before the alert fires. Nothing has started counting."
    pins: {now: for}
    mark: {bgp.for: 20 s, errs.for: 60 s, down.for: 30 s}
  - caption: "So /api/v1/rules shows each rule inactive, with health ok: it ran without an error."
    pins: {now: state}
    mark: {bgp.state: {text: "inactive, health ok", tone: ok}, errs.state: {text: "inactive, health ok", tone: ok}, down.state: {text: "inactive, health ok", tone: ok}}
  - caption: "Prometheus sends Alertmanager nothing; amtool lists no alert and the pager has not written its log yet. A quiet pager is the normal state."
    pins: {now: am}
    mark: {bgp.am: {text: no alert, tone: muted}, errs.am: {text: no alert, tone: muted}, down.am: {text: no alert, tone: muted}}
```

### What happened

All three rules loaded (`health ok`) and are `inactive`: every expression returns nothing, because every session is up, no interface has errors and every target answers. Prometheus found one Alertmanager. The rules run every 5 seconds whether or not anyone looks, which is the point.

```quiz
question: "Right after loading the rules, with nothing broken, what state are the alerts in?"
choices:
  - text: "inactive, because every expression returns nothing"
    correct: true
    why: "An alert is pending or firing only while its expression returns a series."
  - text: "pending, waiting for for: to pass"
    why: "Pending needs a result from the expression first."
  - text: "resolved"
    why: "Resolved is a message about an alert that fired; these never fired."
```

```quiz
question: "Who evaluates the alerting rules, and who sends the notification?"
choices:
  - text: "Prometheus evaluates them every 5 seconds; Alertmanager groups and sends the notification"
    correct: true
    why: "Prometheus decides that something is wrong; Alertmanager decides who hears and when."
  - text: "Alertmanager evaluates and sends"
    why: "Alertmanager has no metrics; it only receives alerts from Prometheus."
  - text: "Grafana evaluates them when a dashboard is open"
    why: "The rules run in Prometheus whether or not anyone is looking."
```

<details class="deeper"><summary>Going deeper: how an alert travels, and what the webhook carries</summary>

**Prometheus to Alertmanager.** While an alert fires, Prometheus re-sends it to Alertmanager's
`/api/v2/alerts` on every evaluation, at most once a minute by default
(`--rules.alert.resend-delay`). Each copy carries the alert's labels, annotations, `startsAt`, and
an `endsAt` four resend intervals (or four evaluation intervals, whichever is longer) in the future. If the copies stop (Prometheus crashed, or the
network between them broke), Alertmanager treats the alert as resolved once `endsAt` passes. When
the expression stops returning the series, Prometheus sends one last copy with `endsAt` set to now.

**Identity.** Alertmanager identifies an alert by its full label set (hashed into a
**fingerprint**). Two Prometheus servers scraping the same router and sending identical labels
produce one alert, not two. That is how a highly available pair of Prometheus servers avoids double
pages, and why the `instance` and `replica` labels are usually handled with care.

**The webhook message** (version `4` of the format) is one JSON object per group:

| Field | Meaning |
|---|---|
| `status` | `firing` if any alert in the group fires, else `resolved` |
| `receiver` | the receiver that matched in the route |
| `groupLabels` | the `group_by` labels and their values for this group |
| `commonLabels`, `commonAnnotations` | labels and annotations every alert in the group shares |
| `alerts[]` | each alert: `status`, `labels`, `annotations`, `startsAt`, `endsAt`, `fingerprint` |
| `groupKey` | identifies the group, so a receiver can update an existing ticket instead of opening a new one |
| `truncatedAlerts` | how many alerts were left out if `max_alerts` limited the message |

</details>

## Part 2 — Break it and watch it fire

**Predict:** `for:` is 20 seconds, rules run every 5, and `group_wait` is 5. Roughly how long after the shutdown will the pager log its first line? Make your guess, then step through the card below to check it.

```show
title: "pending → firing → page"
text: "Live: BGP (Transmission Control Protocol (TCP) port 179) on r1–r3; do Task 2 and watch the NOTIFICATION, then silence. Simulate shows the alert's whole path with this run's times."
live:
  link: r1:eth2
  filter: tcp port 179
  label: "BGP"
  color: "#c92a2a"
start:
  ports:
    r1:eth2: {text: "BGP up", tone: ok}
tables:
  "monitor: BGPPeerDown":
    columns: [field, value]
    rows:
      - [state, inactive]
      - [pager, "0 lines"]
simulate:
  - caption: "03:46:18. r3 shuts the session and sends r1 a NOTIFICATION: Cease, subcode Hard Reset, with the reason, administrative shutdown, inside."
    send:
      - {from: r3, to: r1, label: "NOTIFICATION Cease", color: "#c92a2a"}
    ports: {r1:eth2: {text: "BGP down", tone: bad}}
  - caption: "03:46:24. The next scrape of r1's exporter sees frr_bgp_peer_up 0 for 10.255.0.3; the rule returns that series. The alert is pending: nothing is sent yet."
    send:
      - {from: monitor, to: r1, label: "GET :9500", color: "#1c7ed6"}
      - {from: r1, to: monitor, label: "peer_up{r3} 0", color: "#c92a2a", at: 0.8}
    tables: {"monitor: BGPPeerDown": {set: [[state, pending]]}}
  - caption: "03:46:44. Still 0 after the 20 s of for:. The alert turns firing and Prometheus posts it to Alertmanager on 127.0.0.1:9093."
    tables: {"monitor: BGPPeerDown": {set: [[state, firing]]}}
  - caption: "03:46:49. After group_wait (5 s) Alertmanager sends the group to the pager's webhook: one JSON line, with every label of the series."
    tables: {"monitor: BGPPeerDown": {set: [[pager, "1 line: firing"]]}}
```

```show
title: "pending → firing → page, against the clock"
text: "The same fault as the card above, one row per part of the pipeline and one column per moment of this run."
simplifies: "Four moments of the run in this README; the scrapes and rule evaluations every 5 s between them are left out."
scene:
  type: lanes
  from: "auto-observability-alerts, Task 2 output in this README (Prometheus, Alertmanager, pager log)"
  lanes: [{bgp: r1–r3 BGP}, {rule: "BGP down rule"}, {am: Alertmanager}, {pager: pager}]
  slots: [{t18: "03:46:18"}, {t24: "03:46:24"}, {t44: "03:46:44"}, {t49: "03:46:49"}]
simulate:
  - caption: "03:46:18. r3 shuts the session: r1 gets its closing message (a NOTIFICATION, Cease) and drops the session. The lanes follow the rule BGPPeerDown."
    pins: {now: t18}
    mark: {bgp.t18: {text: "session down (Cease)", tone: bad}}
  - caption: "03:46:24. A scrape of r1's exporter has seen frr_bgp_peer_up 0 for 10.255.0.3, and the rule returns that series: the alert is pending (its activeAt). Nothing is sent yet."
    pins: {now: t24}
    mark: {rule.t24: {text: "waiting (pending)", tone: warn}}
  - caption: "03:46:44. Still 0 after the 20 s of for:. The alert turns firing and Prometheus sends it to Alertmanager, whose Starts At says 03:46:44."
    pins: {now: t44}
    mark: {rule.t44: {text: firing, tone: bad}, am.t44: {text: "received (Starts At)", tone: info}}
  - caption: "03:46:49. After group_wait (5 s) Alertmanager posts the group to the pager's webhook: one JSON line, 31 s after the fault."
    pins: {now: t49}
    mark: {am.t49: {text: webhook POST, tone: info}, pager.t49: {text: "1 line: firing", tone: bad}}
```

**Task 2.** On `r3`, administratively shut the BGP session to `r1`. Then watch the alert on `monitor` for about 45 seconds.

```on:r3
configure terminal
router bgp 65000
 neighbor 10.255.0.1 shutdown
end
```

```bash on:monitor
for t in 1 2 3 4 5 6 7 8; do
  echo "== $(date +%T)"
  curl -s http://127.0.0.1:9090/api/v1/alerts | jq -c '.data.alerts[] | {alertname: .labels.alertname, peer: .labels.peer, state, activeAt}'
  sleep 6
done
cat /var/log/pager.jsonl
```

```text
== 03:46:18
== 03:46:24
== 03:46:30
{"alertname":"BGPPeerDown","peer":"10.255.0.3","state":"pending","activeAt":"2026-12-07T03:46:24.797873094Z"}
== 03:46:36
{"alertname":"BGPPeerDown","peer":"10.255.0.3","state":"pending","activeAt":"2026-12-07T03:46:24.797873094Z"}
== 03:46:42
{"alertname":"BGPPeerDown","peer":"10.255.0.3","state":"pending","activeAt":"2026-12-07T03:46:24.797873094Z"}
== 03:46:48
{"alertname":"BGPPeerDown","peer":"10.255.0.3","state":"firing","activeAt":"2026-12-07T03:46:24.797873094Z"}
== 03:46:54
{"alertname":"BGPPeerDown","peer":"10.255.0.3","state":"firing","activeAt":"2026-12-07T03:46:24.797873094Z"}
== 03:47:00
{"alertname":"BGPPeerDown","peer":"10.255.0.3","state":"firing","activeAt":"2026-12-07T03:46:24.797873094Z"}
{"received": "03:46:49", "status": "firing", "alertname": "BGPPeerDown", "labels": {"alertname": "BGPPeerDown", "instance": "10.255.0.1:9500", "job": "frr", "peer": "10.255.0.3", "peer_as": "65000", "router": "r1", "severity": "critical"}, "summary": "r1 has no BGP session to 10.255.0.3"}
```

`r1`'s own view of the session, and why it went down (trimmed):

```on:r1
show bgp ipv4 unicast summary
show bgp neighbors 10.255.0.3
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
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.255.0.2      4      65000         6         8        3    0    0 00:01:53            1        1 FRRouting/10.4.1_git
10.255.0.3      4      65000        10         7        0    0    0 00:00:04       Active        0 FRRouting/10.4.1_git
…
  Connections established 1; dropped 1
  Last reset 00:00:05,  Notification received (Cease/Administrative Shutdown/Hard Reset)
```

Alertmanager's own view, through its command-line client:

```bash on:monitor
amtool --alertmanager.url=http://127.0.0.1:9093 alert query
```

```text
Alertname    Starts At                Summary                              State   
BGPPeerDown  2026-12-07 03:46:44 UTC  r1 has no BGP session to 10.255.0.3  active  
```

### What happened

The shutdown went in at 03:46:18. `r3` sent `r1` a BGP NOTIFICATION, the message that closes a session, and `r1` dropped the session (`Active`: it keeps trying to reconnect). The next scrape of `r1`'s exporter saw `frr_bgp_peer_up{peer="10.255.0.3"} 0`, and the next rule evaluation made the alert **pending** at 03:46:24. It stayed pending for the 20 seconds of `for:`, turned **firing** at 03:46:44 (Alertmanager's "Starts At"), and after `group_wait` (5 s) Alertmanager posted it: the pager logged it at 03:46:49, 31 seconds after the fault.

The message carries every label of the series, so it names the router and the peer, and the `summary` annotation filled its `{{ $labels.… }}` placeholders. Note who raised it: `r1`, the router that *lost* the session, through the only exporter you run. `r2` lost nothing, and nobody scrapes `r3`'s FRR.

The NOTIFICATION itself, captured on `r1`, is 23 bytes: the 19-byte BGP header, then `06 09 06 02`. Code `6` is Cease and subcode `9` is **Hard Reset** (Request for Comments (RFC) 8538, §3.1); the data carries the real reason, Cease subcode `2`, Administrative Shutdown. Hard Reset tells a peer that supports graceful restart (keeping routes in use while a session restarts) not to keep the routes as stale, and RFC 8538 §5.1 suggests it for an administrative shutdown. That is why `r1` prints `Cease/Administrative Shutdown/Hard Reset`.

```quiz
question: "The fault happened at 03:46:18 and the pager logged at 03:46:49. Which delays add up to those 31 seconds?"
choices:
  - text: "A scrape and a rule evaluation to go pending, 20 s of for:, then 5 s of group_wait"
    correct: true
    why: "Each stage adds its own wait: detect, confirm, then group."
  - text: "Only the 20 s of for:"
    why: "for: is the largest, but scrape, evaluation and group_wait add the rest."
  - text: "BGP's hold timer"
    why: "The session was shut administratively, so r1 knew at once from the NOTIFICATION."
```

```quiz
question: "What does the pending state mean?"
choices:
  - text: "The expression is true, but not yet for the full for: duration"
    correct: true
    why: "Pending filters out short blips before anyone is paged."
  - text: "Alertmanager is waiting for group_wait"
    why: "That happens after firing, inside Alertmanager."
  - text: "Prometheus can't reach the exporter"
    why: "That would be up 0; pending is about how long a rule has been true."
```

<details class="deeper"><summary>Going deeper: routing trees, inhibition and silences</summary>

**Routes are a tree.** The top-level `route` catches everything. Child routes under `routes:` each
have `matchers` (`severity="critical"`, `router=~"r[12]"`) and their own receiver and timings. An
alert walks down the tree and stops at the first child that matches, unless that child sets
`continue: true`, in which case it also tries the next. A typical tree sends `critical` to the
pager, `warning` to a chat room and everything else to email.

**Inhibition** mutes alerts that are only consequences of another. A rule such as "while
`TargetDown` fires for `router="r3"`, mute `BGPPeerDown` alerts with `peer="10.255.0.3"`" keeps the
pager to the cause. Inhibition rules list `source_matchers`, `target_matchers` and the labels that
must be `equal` on both, so one router's outage can't mute another's alerts.

**Silences** are the manual version: a set of matchers, a start, an end, an author and a comment,
created for planned work. Alerts that match are still received and visible, only not sent. A
silence that is too broad (`alertname=~".+"`) or too long hides real outages, which is why the
Security lens suggests alerting on silences being created.

</details>

## Part 3 — Repair it, and why `for:` matters

**Predict:** the session comes back within a few seconds of the repair. Will the "resolved" message reach the pager at once, or wait, and for which setting?

**Task 3.** On `r3`, re-enable the session, then watch the pager log.

```on:r3
configure terminal
router bgp 65000
 no neighbor 10.255.0.1 shutdown
end
```

```bash on:monitor
for t in $(seq 8); do
  echo "== $(date +%T) $(curl -s http://127.0.0.1:9090/api/v1/alerts | jq -c '[.data.alerts[] | .state]') pager lines: $(wc -l < /var/log/pager.jsonl)"
  sleep 5
done
tail -1 /var/log/pager.jsonl
```

```text
== 03:47:12 ["firing"] pager lines: 1
== 03:47:17 ["firing"] pager lines: 1
== 03:47:22 [] pager lines: 2
== 03:47:27 [] pager lines: 2
== 03:47:32 [] pager lines: 2
== 03:47:37 [] pager lines: 2
== 03:47:42 [] pager lines: 2
== 03:47:47 [] pager lines: 2
{"received": "03:47:19", "status": "resolved", "alertname": "BGPPeerDown", "labels": {"alertname": "BGPPeerDown", "instance": "10.255.0.1:9500", "job": "frr", "peer": "10.255.0.3", "peer_as": "65000", "router": "r1", "severity": "critical"}, "summary": "r1 has no BGP session to 10.255.0.3"}
```

```show
title: "firing → resolved"
text: "Live: BGP (TCP 179) on r1–r3; do Task 3 and watch OPEN and KEEPALIVE. Simulate shows the resolution with this run's times."
live:
  link: r1:eth2
  filter: tcp port 179
  label: "BGP"
  color: "#2b8a3e"
start:
  ports:
    r1:eth2: {text: "BGP down", tone: bad}
tables:
  "monitor: BGPPeerDown":
    columns: [field, value]
    rows:
      - [state, firing]
      - [pager, "1 line: firing"]
simulate:
  - caption: "03:47:12. r3 re-enables the neighbor. r1 and r3 exchange OPEN and KEEPALIVE and the session is Established again."
    send:
      - {from: r1, to: r3, label: OPEN, color: "#1c7ed6"}
      - {from: r3, to: r1, label: OPEN, color: "#1c7ed6", at: 0.4}
      - {from: r3, to: r1, label: KEEPALIVE, color: "#2b8a3e", at: 1.0}
    ports: {r1:eth2: {text: "BGP up", tone: ok}}
  - caption: "The next scrape returns peer_up 1; the rule's result is empty, so Prometheus marks the alert resolved and tells Alertmanager."
    send:
      - {from: monitor, to: r1, label: "GET :9500", color: "#1c7ed6"}
      - {from: r1, to: monitor, label: "peer_up{r3} 1", color: "#2b8a3e", at: 0.8}
    tables: {"monitor: BGPPeerDown": {set: [[state, resolved]]}}
  - caption: "03:47:19. Alertmanager waited for group_interval (30 s after the firing message), then sent status resolved, with the same labels, so a pager can close the incident."
    tables: {"monitor: BGPPeerDown": {set: [[pager, "2 lines: resolved"]]}}
```

```show
title: "firing → resolved, against the clock"
text: "The repair, one row per part of the pipeline and one column per poll or pager line of this run."
simplifies: "Four moments of the run in this README; the BGP OPEN and KEEPALIVE exchange and the scrapes between them are left out."
scene:
  type: lanes
  from: "auto-observability-alerts, Task 3 output in this README (Prometheus alerts API, pager log)"
  lanes: [{rule: "BGP down rule"}, {am: Alertmanager}, {pager: pager}]
  slots: [{t12: "03:47:12"}, {t17: "03:47:17"}, {t19: "03:47:19"}, {t22: "03:47:22"}]
start:
  mark: {pager.t12: {text: "1 line: firing", tone: bad}}
simulate:
  - caption: "03:47:12, just after the repair on r3. Prometheus still lists the alert as firing."
    pins: {now: t12}
    mark: {rule.t12: {text: firing, tone: bad}}
  - caption: "03:47:17. Still firing: the session needs a few seconds to come back, and a scrape has to see frr_bgp_peer_up 1."
    pins: {now: t17}
    mark: {rule.t17: {text: firing, tone: bad}}
  - caption: "03:47:19. The alert has resolved, and Alertmanager sends status resolved, exactly one group_interval (30 s) after the firing message of 03:46:49."
    pins: {now: t19}
    mark: {am.t19: {text: "all clear (resolved)", tone: ok}, pager.t19: {text: "2 lines: resolved", tone: ok}}
  - caption: "03:47:22. Prometheus's alert list is empty. The pager holds both lines with the same labels, so it can close the incident."
    pins: {now: t22}
    mark: {rule.t22: {text: no alert, tone: ok}}
```

### What happened

The session re-formed within seconds; the alert left Prometheus's list and Alertmanager marked it resolved. Alertmanager doesn't send a group's changes more often than `group_interval` (30 s): the firing message went at 03:46:49, so the resolved one waited until 03:47:19, exactly 30 seconds later. Same labels, `status: resolved`: a pager or ticket system matches the two and closes the incident.

### What if: a 10-second flap

Now shut the session and bring it back 10 seconds later, shorter than `for:`. Paste on `r3`, then watch on `monitor`:

```sh on:r3
vtysh -c 'configure terminal' -c 'router bgp 65000' -c 'neighbor 10.255.0.1 shutdown'
sleep 10
vtysh -c 'configure terminal' -c 'router bgp 65000' -c 'no neighbor 10.255.0.1 shutdown'
```

```bash on:monitor
for t in 1 2 3 4 5; do echo "== $(date +%T) $(curl -s http://127.0.0.1:9090/api/v1/alerts | jq -c '[.data.alerts[] | .state]') pager lines: $(wc -l < /var/log/pager.jsonl)"; sleep 5; done
prom 'frr_bgp_peer_drops_total{peer="10.255.0.3"}'
prom 'max_over_time(ALERTS{alertname="BGPPeerDown"}[10m])'
```

```text
== 03:48:19 ["pending"] pager lines: 2
== 03:48:24 ["pending"] pager lines: 2
== 03:48:29 [] pager lines: 2
== 03:48:34 [] pager lines: 2
== 03:48:39 [] pager lines: 2
__name__=frr_bgp_peer_drops_total instance=10.255.0.1:9500 job=frr peer=10.255.0.3 router=r1  2
alertname=BGPPeerDown alertstate=pending instance=10.255.0.1:9500 job=frr peer=10.255.0.3 peer_as=65000 router=r1 severity=critical  1
alertname=BGPPeerDown alertstate=firing instance=10.255.0.1:9500 job=frr peer=10.255.0.3 peer_as=65000 router=r1 severity=critical  1
```

The alert went pending, never reached `for:`, and went back to inactive: no page, as designed. But the evidence stayed. `frr_bgp_peer_drops_total` counts 2 drops, and Prometheus keeps a series called `ALERTS` for every pending and firing alert, so `max_over_time(ALERTS…[10m])` shows that `BGPPeerDown` was pending (this flap) and firing (Task 2) in the last ten minutes. A rule on `increase(frr_bgp_peer_drops_total[10m]) > 2` would page for a session that keeps flapping, which `for:` alone hides by design.

```quiz
question: "Why did the resolved message wait until 03:47:19?"
choices:
  - text: "Alertmanager sends a group's changes no more often than group_interval, 30 s after the firing message"
    correct: true
    why: "The firing message went at 03:46:49, so the next update for that group could go 30 s later."
  - text: "The session took 30 s to come back"
    why: "It re-formed within seconds; the wait was in Alertmanager."
  - text: "for: applies to resolving too"
    why: "for: delays firing; the resolved timing came from group_interval."
```

```quiz
question: "A session flaps for 10 seconds, shorter than for:. How can you still be alerted to repeated flapping?"
choices:
  - text: "Alert on increase(frr_bgp_peer_drops_total[10m]) > 2, since the counter remembers every drop"
    correct: true
    why: "for: hides short events by design; a counter of events catches the pattern."
  - text: "Set for: to 0"
    why: "That would page on every blip, the noise for: was meant to prevent."
  - text: "Alertmanager pages for pending alerts if you ask"
    why: "Alertmanager only receives firing alerts."
```

## Implementation notes

- Prometheus 2.52 also offers `keep_firing_for:`, the mirror of `for:`: it keeps an alert firing for a while after the condition clears, so a flapping condition doesn't produce a resolved-and-fire-again message pair each time.
- On `r1` the session to `r3` sits in `Idle` or `Active` (FRR keeps retrying the Transmission Control Protocol (TCP) connection every 30 seconds) while `r3` refuses it; FRR's JSON also reports `"peerState":"OK"` throughout. The exporter only asks whether `state` is `Established`.

## Security lens

- An alerting pipeline is an attack target: stop Prometheus scraping (or block one exporter) and no `BGPPeerDown` can ever fire. That is why `TargetDown` exists, and why real setups add a "dead man's switch" alert that always fires and pages when it *stops* arriving.
- Alertmanager's API on `:9093` accepts silences without a login. An attacker who can reach it can silence `BGPPeerDown` for a week before attacking. Notice it: `amtool --alertmanager.url=http://127.0.0.1:9093 silence query` lists every silence, who created it and why.
- The webhook payload carries labels and annotations. Don't put secrets or customer data in them, and send webhooks over Transport Layer Security (TLS) to receivers you control.
- Stop it: keep Alertmanager on a management address behind authentication, and alert on silences being created.

## Summary

- Prometheus decides whether something is wrong by evaluating rules; Alertmanager decides who is told, how and how often.
- An alerting rule is a query. Every series it returns is an active alert with that series' labels, and an empty result means all is well.
- An alert is pending while its condition is true for less than the rule's "for" time, and nothing is sent. It fires when the condition has held that long.
- The "for" time keeps short flaps from paging anyone, and the price is that a real outage is reported that much later.
- Grouping puts related alerts in one message. The group wait delays a group's first message, and the group interval spaces the messages about its changes.
- You broke r3's session to r1, and the pager heard 31 seconds later: a scrape and a rule evaluation, 20 seconds pending, then 5 seconds of group wait.
- After the repair, the resolved message waited for the group interval, 30 seconds after the firing one.
- A 10-second flap paged nobody, but the drop counter and Prometheus's own record of alerts kept the evidence.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Alerting rule | A query evaluated on a timer; every series it returns is an active alert | Who does what |
| Pending | The expression returns the series, but for less than the rule's "for" time | The alert lifecycle |
| Firing | The expression has returned the series for at least that time, and Alertmanager is told | The alert lifecycle |
| Resolved | An alert that fired and whose expression no longer returns the series | The alert lifecycle |
| Flapping | A condition that comes and goes within seconds | The alert lifecycle |
| Group | Alerts that share chosen labels and travel in one message | Grouping and timing in Alertmanager |
| Group wait | How long a new group waits for its siblings before the first message | Grouping and timing in Alertmanager |
| Group interval | The least time before a group's changes are sent | Grouping and timing in Alertmanager |
| Receiver | Where Alertmanager delivers a notification, here a webhook | Who does what |
| Inhibition | Muting alerts that are only consequences of another | Part 2 |
| Silence | A mute for matching alerts with a start and an end, for planned work | Part 2 |

## Verify

```console
labctl check auto-observability-alerts
```

## Further consideration

1. `BGPPeerDown` fires from `r1`'s point of view. If `r1` itself lost power, which alert would fire, and which would not? How would you design rules so one dead router doesn't page as five different problems?
2. What `for:` would you give a core link-down alert, and what would you give "disk 90% full"? What sets the trade-off in each case?
3. A silence hides `BGPPeerDown` during planned work on `r3`. How would you make sure the silence ends with the work, and that nobody silences more than they meant to?

## Reference

- [Prometheus: alerting rules](https://prometheus.io/docs/prometheus/latest/configuration/alerting_rules/): `for:`, `keep_firing_for:` (prevents flapping resolved/firing oscillation), labels, annotations, the `ALERTS` series (Concepts, Task 1, What if)
- [Prometheus `rules/alerting.go`](https://github.com/prometheus/prometheus/blob/main/rules/alerting.go) and [command-line flags](https://prometheus.io/docs/prometheus/latest/command-line/prometheus/): `--rules.alert.resend-delay` default 1m; `endsAt` = now + 4 × max(evaluation interval, resend delay) (Going deeper).
- Jamie Wilkinson, ["Practical Alerting from Time-Series Data"](https://sre.google/sre-book/practical-alerting/), chapter 10 of Google's *Site Reliability Engineering*, edited by Beyer, Jones, Petoff and Murphy, O'Reilly, 2016 ([Preface](https://sre.google/sre-book/preface/)): Borgmon's central Alertmanager (routing, inhibition, deduplication across Borgmon); a minimum duration against flapping, typically at least two rule evaluation cycles (Introduction, Concepts).
- [Wikipedia: Prometheus (software), History](https://en.wikipedia.org/wiki/Prometheus_(software)#History): the design was influenced by Borgmon (Introduction).
- [Prometheus: alerting overview](https://prometheus.io/docs/alerting/latest/overview/): the split between Prometheus and Alertmanager (Concepts)
- [Alertmanager: configuration](https://prometheus.io/docs/alerting/latest/configuration/): route, `group_by`, `group_wait`, `group_interval`, `repeat_interval`, webhook receiver and `send_resolved` (Task 1, Part 3); webhook payload version 4 fields, `continue`, `source_matchers`/`target_matchers`/`equal` (Going deeper)
- [Prometheus: alerting best practices](https://prometheus.io/docs/practices/alerting/): alert on symptoms, avoid flapping pages (Concepts)
- [RFC 4271 §6.7](https://www.rfc-editor.org/rfc/rfc4271.html#section-6.7) and [RFC 4486](https://www.rfc-editor.org/rfc/rfc4486.html): the Cease NOTIFICATION and its administrative shutdown subcode (Part 2)
- [RFC 8538 §3.1, §5.1, §8](https://www.rfc-editor.org/rfc/rfc8538.html): the Hard Reset Cease subcode (9), its data carrying the inner code and subcode, and the suggestion to use it for administrative shutdown (Part 2)
- Live capture from this lab (FRR 10.4, Dec 2026): `r3`'s NOTIFICATION on `r1`, `03 06 09 06 02` after the marker and length (Part 2)
- [FRR: BGP](https://docs.frrouting.org/en/latest/bgp.html): `neighbor … shutdown` (Task 2)
- [FRR 10.4 `bgpd/bgpd.h`](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgpd.h): `BGP_DEFAULT_CONNECT_RETRY 30`, the 30-second connect retry with `frr defaults traditional` (Implementation notes)
