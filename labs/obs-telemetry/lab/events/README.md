<!-- only: srl -->
# State changes to pages: on-change gNMI against a scraped FRR router
<!-- /only -->
<!-- only: frr -->
# From a pulled link to a page: alerts on scraped BGP state
<!-- /only -->

## Introduction

**Where the story starts.** The module's reading, `tel-primer`, tells where streaming telemetry came from, and the first two labs of this series built a pipeline into Prometheus (`tel-lab-pipeline`) and measured what its interval can see of a burst (`tel-lab-compare`). Both were about counters, numbers read on a schedule. This lab is about states: a link or a session that is up one moment and down the next.

**The problem this lab solves.** A counter can wait for the next reading; a failure can't. When a link goes down, the engineer on call should be paged within seconds, and each step between the router and the pager can add a wait. The older answer in the Simple Network Management Protocol (SNMP) is a trap, a notification the device sends to say that an event has occurred (Request for Comments (RFC) 3416, [§4.2.6](https://www.rfc-editor.org/rfc/rfc3416.html#section-4.2.6)). The streaming answer is an **on-change** subscription in the gRPC Network Management Interface (gNMI): the router sends a value when it changes, with its own timestamp, and nothing while nothing happens. A router that can only be scraped, such as FRRouting (FRR), is read on the collector's schedule instead.

**Where on-change came from.** An on-change subscription sends a full copy of the current values first, and then only changes. That requirement was spelled out in version 0.2.2 of the gNMI specification, of March 7, 2017, which added "clarifications" of on-change subscriptions and the initial sync ([gNMI specification](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md), revision history).

**Where this lab fits.** This is the last of three labs in the `tel-lab` series, in the Observability area's telemetry module. You pull a link, time how long each pipeline takes to page, and see what a pulled pipeline misses. After it, `tel-troubleshooting` closes the module.

## Before you start

<!-- only: srl -->
- `tel-lab-compare`: the same link through three pipelines, and what cadence decides. This lab starts with both earlier labs' pipelines in place.
- `auto-observability-alerts`: Prometheus alert rules, and Alertmanager's routes (which alert goes where) and receivers (who gets it).
- `snmp-scale-traps`: a Simple Network Management Protocol (SNMP) trap when a link goes down, the older way of hearing about a change at once.
<!-- /only -->
<!-- only: frr -->
**This is the FRR version of `tel-lab-events`.** FRRouting (FRR) has no gRPC Network Management Interface (gNMI) server, so there is no **on-change subscription** here: nothing on the router tells the collector "this session just went down". What an FRR-only learner can't see in this lab: a router pushing a state change the moment it happens, with the **router's own timestamp** on it, and a **subscription** that keeps doing so without being asked again.

Here every change waits for the next scrape, and carries the collector's time. The SR Linux version, `tel-lab-events`, pages from an on-change gNMI subscription on the same kind of failure; this lab ends by comparing the two.

- `tel-pipeline-frr`: frr_exporter, node_exporter and the textfile collector on these routers, and the `router` label. Its `bgp-textfile` script comes back here in Part 4.
- `tel-compare-frr`: why a sample interval longer than an event can't show the event.
- `auto-observability-alerts`: alerting rules, `for:`, and what Alertmanager does with an alert.
<!-- /only -->

## Scenario

<!-- only: srl -->
When the `srl1`–`r1` link goes down, customers behind `srl1` lose `srv1` until it comes back. The on-call engineer should be paged within seconds. Both routers at the ends of the link know at once; the question is how fast each one's telemetry turns that into a page. `srl1` can push its state on change over the gRPC Network Management Interface (gNMI). `r1`, an FRRouting (FRR) router, can only be scraped.
<!-- /only -->
<!-- only: frr -->
The team pages on Border Gateway Protocol (BGP) sessions going down. The pager rings, the engineer looks, and the session is already back. The next week a session **flaps** (goes down and comes back) twice in a minute, and the pager stays silent. The team wants to know two things: how long does it take, today, from a link failing to the pager ringing? And what does the pipeline miss?

The network is `tel-pipeline-frr`'s: three FRR routers, each in its own autonomous system (AS), with external BGP (eBGP) sessions between them, `cli1` behind `r1`, `srv1` behind `r2`, and `collector` behind `r3`. Every router runs frr_exporter and node_exporter (network and textfile collectors only), and `bgp-textfile` writes each session's established and dropped counts every 15 seconds. On `collector`, Prometheus scrapes both exporters every 15 seconds and sends alerts to Alertmanager, which sends every alert to `pager`: a stand-in for a paging service that writes each page it receives, with the time, to `/var/log/pager.jsonl`.
<!-- /only -->

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
<!-- only: srl -->
| cli1 | a customer's host | | eth1 192.168.1.10/24 → srl1 |
| srl1 | SR Linux, autonomous system (AS) 65001, a gNMI target | 10.255.0.1 | e1-1 192.168.1.1/24 → cli1, e1-2 10.0.1.0/31 → r1, e1-3 172.16.1.1/24 → collector |
| r1 | FRR, AS 65000, node_exporter, frr_exporter and snmpd | 10.255.0.3 | eth1 10.0.1.1/31 → srl1, eth2 10.0.2.0/31 → srl2, eth3 172.16.3.1/24 → collector |
| srl2 | SR Linux, AS 65002, a gNMI target | 10.255.0.2 | e1-1 10.0.2.1/31 → r1, e1-2 192.168.2.1/24 → srv1, e1-3 172.16.2.1/24 → collector |
| srv1 | a server | | eth1 192.168.2.10/24 → srl2 |
| collector | gnmic, Prometheus, Alertmanager, Grafana, the pager hook | | eth1 172.16.1.10/24 → srl1, eth2 172.16.2.10/24 → srl2, eth3 172.16.3.10/24 → r1 |
<!-- /only -->
<!-- only: frr -->
| r1 | FRR, AS 65001; node_exporter :9100, frr_exporter :9342 | 10.255.0.1 | eth1 192.168.11.1/24 → cli1, eth2 10.0.12.0/31 → r2, eth3 10.0.13.0/31 → r3 |
| r2 | FRR, AS 65002; the same | 10.255.0.2 | eth1 192.168.22.1/24 → srv1, eth2 10.0.12.1/31 → r1, eth3 10.0.23.0/31 → r3 |
| r3 | FRR, AS 65003; the same | 10.255.0.3 | eth1 10.0.13.1/31 → r1, eth2 10.0.23.1/31 → r2, eth3 192.168.100.1/24 → collector |
| cli1, srv1 | hosts | | eth1 192.168.11.10/24, 192.168.22.10/24 |
| collector | Prometheus 2.52 (:9090), Alertmanager 0.27 (:9093), pager (:9099), Grafana 11.0 (:3000) | | eth1 192.168.100.10/24 |
<!-- /only -->

<!-- only: srl -->
You pull the link from `r1`'s end, with `ip link set eth1 down`: the virtual cable's other end, `srl1`'s ethernet-1/2, loses its carrier as a real port would. The Border Gateway Protocol (BGP) session over the link drops with it, on both routers. The collector's own links to the routers stay up, so telemetry keeps flowing.
<!-- /only -->
<!-- only: frr -->
You'll fail one link, r1–r2, from r1's side, with the lab's `pull eth2` and `restore eth2`: they take the interface down or up and print the time to the millisecond.
<!-- /only -->

## Concepts for this lab

<!-- only: srl -->
**On change.** An on-change subscription sends a value once when it subscribes, then again only when it changes, with the router's timestamp of the change ([gNMI specification](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md), §3.5.1.5.2, stream subscriptions). Nothing is sent while nothing happens, so on-change is both the quickest and the cheapest way to watch state.
<!-- /only -->
<!-- only: frr -->
**A state, a scrape, a rule, a route.** Four things stand between a session going down and a page:
<!-- /only -->

<!-- only: srl -->
The first full copy is not a courtesy. The specification says the target must first send updates for every path that matches, and only then send changes (§3.5.1.5.2). The effect: a collector that connects after a link went down still learns that it is down.
<!-- /only -->
<!-- only: frr -->
1. **FRR notices.** When an interface to an eBGP neighbor goes down, bgpd resets the session at once instead of waiting for its hold timer, the time BGP allows between messages from a neighbor (Request for Comments (RFC) [4271 §4.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.2)): `bgp fast-external-failover`, on by default ([FRR BGP](https://docs.frrouting.org/en/latest/bgp.html#clicmd-bgp-fast-external-failover)).
2. **The next scrape.** frr_exporter reports `frr_bgp_peer_state`: 1 when the session is Established, 0 when it isn't ([frr_exporter](https://github.com/tynany/frr_exporter#bgp)). Prometheus only learns the new value when it next scrapes: up to one scrape interval later.
3. **The next rule evaluation.** Prometheus evaluates alerting rules on its own clock, every `evaluation_interval` (or the rule group's `interval`). An alert with no `for:` fires at the first evaluation that finds the expression true; with `for: 1m`, it waits a minute of true evaluations first ([alerting rules](https://prometheus.io/docs/prometheus/latest/configuration/alerting_rules/)).
4. **Alertmanager's route.** It has three waits ([Alertmanager configuration](https://prometheus.io/docs/alerting/latest/configuration/#route)):
   - `group_wait` (30 seconds by default): a firing alert that starts a new group waits this long before its first notification, so other alerts of the same group can join it.
   - `group_interval` (5 minutes by default): the wait before a notification about changes to the group.
   - `repeat_interval` (4 hours): the wait before the same page is sent again.
<!-- /only -->

<!-- only: srl -->
The same section lets a collector leave the choice to the router: in target-defined mode, the router picks on-change for leaves driven by events, such as a state, and sampling for counters.

**From an event to a page.** A page is the end of a chain, and every link in it can wait:

```mermaid
flowchart LR
  subgraph push["srl1, pushed"]
    A1["link down"] --> A2["on-change update<br/>(srl1's time)"] --> A3["gnmic event-trigger<br/>http action"]
  end
  subgraph pull["r1, pulled"]
    B1["link down<br/>session down"] --> B2["next scrape of<br/>frr_exporter"] --> B3["next evaluation of<br/>the alert rule"]
  end
  A3 -->|"POST /api/v2/alerts"| AM["Alertmanager<br/>group_wait 1 s"]
  B3 -->|"firing alert"| AM
  AM -->|"webhook"| P["the pager"]
```

- **gnmic's event-trigger processor** runs a condition, written in jq (a command-line tool for filtering JavaScript Object Notation (JSON)), on each event, and when it holds, runs **actions**. An `http` action sends a request built from a template ([gnmic event-trigger](https://gnmic.openconfig.net/user_guide/event_processors/event_trigger/), [gnmic actions](https://gnmic.openconfig.net/user_guide/actions/actions/)). gnmic 0.49 has no Alertmanager output (in this lab's dispatch capture, `type: alertmanager` failed with `unknown output type: "alertmanager"`), so the action posts straight to Alertmanager's application programming interface (API).
- **Alertmanager's API** takes a list of alerts, each with labels and optional `startsAt` and `endsAt`. An alert without `endsAt` stays firing for `resolve_timeout`, 5 minutes by default; an alert whose `endsAt` has passed is resolved ([Alertmanager alerts API](https://prometheus.io/docs/alerting/latest/alerts_api/), [configuration](https://prometheus.io/docs/alerting/latest/configuration/)). Clients are expected to send the end themselves.
- **A Prometheus alert rule** is evaluated every evaluation interval (the default is 1 minute); with no `for:`, it fires at the first evaluation that finds the expression true ([Prometheus alerting rules](https://prometheus.io/docs/prometheus/latest/configuration/alerting_rules/)). The expression only sees what the last scrape brought.
- **Alertmanager's `group_wait`** holds the first notification of a new group to collect others with it: 30 s by default, 1 s in this lab so it doesn't hide the rest ([Alertmanager configuration](https://prometheus.io/docs/alerting/latest/configuration/)).
<!-- /only -->
<!-- only: frr -->
So the worst case at today's settings is a scrape interval, plus an evaluation interval, plus `group_wait`: 15 + 15 + 30 seconds, about a minute. The average is less, because the failure lands somewhere inside each interval.
<!-- /only -->

**Why a rule and a page are two programs, and why the page waits.** Prometheus's documentation draws the line itself: alerting rules are good at working out what is broken right now, but they are "not a fully-fledged notification solution", so the notifying is left to Alertmanager ([alerting rules](https://prometheus.io/docs/prometheus/latest/configuration/alerting_rules/)).

Alertmanager's own reason for grouping is an outage: when a network partition leaves many service instances unable to reach a database and each instance alerts on its own, hundreds of alerts can fire at once, and the person on call wants a single page that still says which instances were hit ([Alertmanager](https://prometheus.io/docs/alerting/latest/alertmanager/), "Grouping"). Its group wait is the price of that page: the first alert of a group is held so its neighbors can join it.

The same rules page also offers a setting that keeps an alert firing for a while after its condition was last met, which it says can prevent flapping alerts (alerts that fire, resolve and fire again). That cuts repeat pages; it doesn't make a flap that no scrape saw visible.

<!-- only: srl -->
**The pager.** A small **webhook** (a web address that Alertmanager sends each notification to) on `collector` stands in for a paging service: it writes each notification Alertmanager sends, with the time it arrived. `pages` prints them.
<!-- /only -->
<!-- only: frr -->
**State against a count.** A gauge says what is true when it is read. If a session goes down and comes back between two scrapes, every scrape sees 1, and the gauge holds no trace. A counter that counts the downs keeps the evidence: whenever it is read, it is higher than before. FRR keeps such counts per neighbor (`connectionsEstablished`, `connectionsDropped` in `show bgp neighbors json`), but frr_exporter 1.12 doesn't export them, which is why `tel-pipeline-frr` added `bgp-textfile`. On gNMI the router would send the change itself, on change, with its timestamp, however short it was.
<!-- /only -->

## Part 1 — Watching the state

<!-- only: srl -->
**Task 1.** On `collector`, subscribe on change to `srl1`'s link to `r1` and its BGP session with `r1`, writing every event to a file:
<!-- /only -->
<!-- only: frr -->
Look at the state first. Every session, from both ends:
<!-- /only -->

<!-- only: srl -->
```bash on:collector
cat > /etc/gnmic/events.yaml <<'YML'
username: admin
password: NokiaSrl1!
skip-verify: true
encoding: json_ietf
targets:
  srl1: {address: "172.16.1.1:57400"}
subscriptions:
  state:
    paths:
      - "/interface[name=ethernet-1/2]/oper-state"
      - "/network-instance[name=default]/protocols/bgp/neighbor[peer-address=10.0.1.1]/session-state"
    stream-mode: on-change
outputs:
  log:
    type: file
    filename: /var/log/tel-events.json
    format: event
YML
gnmic-ctl start events
```
<!-- /only -->
<!-- only: frr -->
```sh on:collector
prom 'frr_bgp_peer_state'
```
<!-- /only -->

<!-- only: srl -->
Then pull the link for 2 seconds, from `r1`:
<!-- /only -->
<!-- only: frr -->
Six lines, each 1: three sessions, each seen from both routers. Now the rule.
<!-- /only -->

<!-- only: srl -->
```bash on:r1
ip link set eth1 down; sleep 2; ip link set eth1 up
```
<!-- /only -->
<!-- only: frr -->
**Task 1.** Write the rule file `/etc/prometheus/rules/bgp.yml` with one alert, `BGPPeerDown`, on a session whose state is 0:
<!-- /only -->

<!-- only: srl -->
And read what `srl1` said, one line per event, with its time:
<!-- /only -->
<!-- only: frr -->
```sh on:collector
cat > /etc/prometheus/rules/bgp.yml <<'YML'
groups:
  - name: bgp
    rules:
      - alert: BGPPeerDown
        expr: frr_bgp_peer_state == 0
        labels: {severity: page}
        annotations:
          summary: "{{ $labels.router }}: BGP session to {{ $labels.peer }} is down"
YML
promtool check rules /etc/prometheus/rules/bgp.yml && reload-prom
```
<!-- /only -->

<!-- only: srl -->
```bash on:collector
jq -r '.[] | "\(.timestamp / 1e9 | strftime("%H:%M:%S")) \(.values | to_entries[0] | "\(.key | split("/") | last)=\(.value)")"' /var/log/tel-events.json
```
<!-- /only -->
<!-- only: frr -->
| Line | Meaning |
|---|---|
| `expr: frr_bgp_peer_state == 0` | every series that is 0 at this evaluation becomes one alert, with that series' labels: `router`, `peer`, `peer_as` and the rest |
| no `for:` | fire at the first evaluation that finds it, without waiting |
| `labels: {severity: page}` | a label added to the alert, for Alertmanager to route on |
| `annotations` | text for the person paged, filled from the series' labels |
<!-- /only -->

<!-- only: srl -->
From this lab's dispatch capture, the recorded output of a test run (Dec 24, 2026, run 20261224-222855), a 2-second pull sent at 06:52:48.407 Coordinated Universal Time (UTC) (the times trimmed to seconds; the file has nanoseconds):
<!-- /only -->
<!-- only: frr -->
The `prometheus.yml` already has `rule_files: ['/etc/prometheus/rules/*.yml']` and an `alerting` section pointing at Alertmanager on 127.0.0.1:9093. Look at Alertmanager's route in `/etc/alertmanager/alertmanager.yml`: one receiver, `pager`, a webhook (a web address Alertmanager sends each notification to) at `http://127.0.0.1:9099/`, with `group_by: [alertname, router]` and `group_wait: 30s`. `group_interval` is 10 seconds instead of the default 5 minutes, so that a second page in this lab doesn't wait 5 minutes.
<!-- /only -->

<!-- only: srl -->
```text
06:52:40 oper-state=up
06:52:40 session-state=established
06:52:48 oper-state=down
06:52:48 session-state=idle
06:52:49 session-state=active
06:52:50 oper-state=up
06:53:03 session-state=opensent
06:53:03 session-state=openconfirm
06:53:03 session-state=established
```
<!-- /only -->
<!-- only: frr -->
```show
title: "A session going down, step by step"
text: "Four steps, each with its own clock. None of them knows when the link failed; each one notices at its next turn."
simplifies: "Prometheus also resends firing alerts to Alertmanager on its own interval; that's left out here."
scene:
  type: ladder
  from: "tel-events-frr: FRR 10.4, frr_exporter 1.12.0, Prometheus 2.52, Alertmanager 0.27"
  parties: [{r1: "r1 bgpd"}, {exp: frr_exporter}, {prom: Prometheus}, {am: Alertmanager}, {pager: pager}]
simulate:
  - caption: "eth2 goes down. bgpd resets the session to r2 at once (fast-external-failover). frr_exporter would now say 0, if anyone asked."
    send: [{from: r1, to: exp, label: "session Idle"}]
  - caption: "Prometheus asks at its next scrape, up to 15 s later: frr_bgp_peer_state{peer=\"10.0.12.1\"} 0."
    send: [{from: prom, to: exp, label: "GET /metrics"}, {from: exp, to: prom, label: "peer_state 0"}]
  - caption: "At the next rule evaluation, up to 15 s later again, frr_bgp_peer_state == 0 matches: BGPPeerDown fires, and Prometheus sends it to Alertmanager."
    send: [{from: prom, to: am, label: "BGPPeerDown firing"}]
  - caption: "A new group (BGPPeerDown, r1): Alertmanager waits group_wait, 30 s, then posts to the webhook. The pager writes down the time."
    send: [{from: am, to: pager, label: "POST, after group_wait"}]
```
<!-- /only -->

<!-- only: srl -->
The first two lines are the values at subscription time; after that, only changes. In the capture's five timed pulls, srl1 stamped the link down 13 to 24 milliseconds after the time printed just before the `ip link` command (srl1's timestamps against r1's clock; the lab's containers share one host). The BGP session followed within 32 milliseconds.
<!-- /only -->
<!-- only: frr -->
**What happened.** Prometheus loaded the rule; `curl -s http://127.0.0.1:9090/api/v1/rules | jq '.data.groups[].rules[] | {name, health, state}'` shows it with `health: ok` and `state: inactive`. "ok" means the expression evaluated without an error, not that it is the expression you meant. The second ticket of `tel-troubleshooting-frr` comes back to that.
<!-- /only -->

<!-- only: srl -->
When the link came back, SR Linux's BGP took 13 seconds to reach Established again after the 2- and 10-second pulls, and 23 seconds after the 20-second ones: it waits to retry the connection. A BGP alert stays on for that long after the link is back.

The event's value names carry the YANG (Yet Another Next Generation) module of each element, `/srl_nokia-interfaces:interface/oper-state`, because the JSON_IETF encoding (JSON for YANG, Request for Comments (RFC) 7951) names them that way. The conditions in Part 2 have to match them exactly.

```show
title: "A session going down, step by step"
text: "The 2-second pull of Task 1, event by event, from this lab's dispatch capture."
simplifies: "Times as seconds after the time printed on r1 just before the pull (1798181568.407), from srl1's millisecond timestamps."
scene: {type: table, from: "tel-lab-events dispatch capture 20261224-222855 (Mac), Dec 24"}
tables:
  "srl1's on-change events":
    columns: [after the pull, leaf, value]
    rows:
      - ["+0.02 s", "oper-state", "down"]
      - ["+0.05 s", "session-state", "idle"]
      - ["+1.0 s", "session-state", "active"]
      - ["+2.0 s", "oper-state", "up"]
      - ["+15.1 s", "session-state", "established"]
simulate:
  - caption: "The link's state changed, and srl1 sent it at once, stamped with its own time."
    mark: {"srl1's on-change events": {"+0.02 s": {value: bad}}}
  - caption: "BGP follows: the session drops to idle, then starts trying again (active)."
    mark: {"srl1's on-change events": {"+0.05 s": {value: bad}, "+1.0 s": {value: warn}}}
  - caption: "The link was down for 2 s. When it came back, BGP took another 13 s to be Established."
    mark: {"srl1's on-change events": {"+2.0 s": {value: ok}, "+15.1 s": {value: ok}}}
```

```quiz
question: "The link stays up for an hour after Task 1. What does srl1 send on the events subscription in that hour?"
choices:
  - text: "Nothing: on change sends again only when a value changes"
    correct: true
    why: "After the first values at subscription time, an on-change subscription is quiet until the state changes. That's why it's cheap, and also why a quiet stream can't tell you the collector is still alive."
  - text: "oper-state=up every 10 seconds, like Part 1 of tel-lab-pipeline"
    why: "That was a sample subscription, which sends on a clock. On change has no clock, only changes."
  - text: "A heartbeat every minute, so gnmic knows the stream is alive"
    why: "The subscription in Task 1 asks for no heartbeat, and the capture's file shows no events between the pulls. Nothing arrives while nothing changes."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "BGPPeerDown has no for: clause. What does that change?"
choices:
  - text: "The alert is never sent to Alertmanager"
    why: "Without for:, the alert fires at once; it's sent like any firing alert."
  - text: "The alert fires at the first evaluation where the expression is true, without a pending phase"
    correct: true
    why: "for: sets how long the expression must stay true while the alert is pending. With none, the first true evaluation fires it."
  - text: "Alertmanager skips group_wait for it"
    why: "group_wait is Alertmanager's, set on the route; the rule can't change it."
```
<!-- /only -->

## Part 2 — Pull the link and time the page

<!-- only: srl -->
**Task 2.** Start Alertmanager with the pager as its receiver, then add two triggers to the events collector: one that posts an alert when the link goes down, one that resolves it when it comes up.
<!-- /only -->
<!-- only: frr -->
**Task 2.** Pull r1–r2 on r1's side. `pull` prints the time; `wait-page` watches the pager and says how long the page took:
<!-- /only -->

<!-- only: srl -->
```bash on:collector
cat > /etc/alertmanager/alertmanager.yml <<'YML'
route:
  receiver: pager
  group_by: [alertname, source, interface, peer]
  group_wait: 1s
  group_interval: 5s
  repeat_interval: 1h
receivers:
  - name: pager
    webhook_configs: [{url: "http://127.0.0.1:5001/", send_resolved: true}]
YML
svc start alertmanager
```
<!-- /only -->
<!-- only: frr -->
```sh on:r1
t=$(python3 -c 'import time; print(time.time())'); pull eth2
wait-page BGPPeerDown 10.0.12.1 "$t"
```
<!-- /only -->

<!-- only: srl -->
Then rewrite `events.yaml` with the processors and actions (the whole file is in the solution; here are the new parts, under the output and at the end):
<!-- /only -->
<!-- only: frr -->
While you wait, look at the session from r1 (`vtysh -c 'show bgp summary'`: 10.0.12.1 is no longer Established) and at the alert in Prometheus: [open Prometheus](web:collector:9090) and its **Alerts** page, where BGPPeerDown goes from inactive to firing; then [open Alertmanager](web:collector:9093), where it sits during `group_wait`. When the page has arrived, look at the pager's log, and put the link back:
<!-- /only -->

<!-- only: srl -->
```yaml
outputs:
  log:
    type: file
    filename: /var/log/tel-events.json
    format: event
    event-processors: [link-down, link-up]
processors:
  link-down:
    event-trigger:
      condition: '.values["/srl_nokia-interfaces:interface/oper-state"] == "down"'
      actions: [page]
  link-up:
    event-trigger:
      condition: '.values["/srl_nokia-interfaces:interface/oper-state"] == "up"'
      actions: [resolve]
actions:
  page:
    name: page
    type: http
    method: POST
    url: http://127.0.0.1:9093/api/v2/alerts
    headers: {Content-Type: application/json}
    timeout: 5s
    body: '[{"labels": {"alertname": "LinkDownGNMI", "source": "{{ index .Input.Tags "source" }}", "interface": "{{ index .Input.Tags "interface_name" }}"}}]'
  resolve:
    name: resolve
    type: http
    method: POST
    url: http://127.0.0.1:9093/api/v2/alerts
    headers: {Content-Type: application/json}
    timeout: 5s
    body: '[{"labels": {"alertname": "LinkDownGNMI", "source": "{{ index .Input.Tags "source" }}", "interface": "{{ index .Input.Tags "interface_name" }}"}, "endsAt": "2000-01-01T00:00:00Z"}]'
```
<!-- /only -->
<!-- only: frr -->
```sh on:collector
pager-log
```
<!-- /only -->

<!-- only: srl -->
```bash on:collector
gnmic-ctl restart events
```
<!-- /only -->
<!-- only: frr -->
```sh on:r1
restore eth2
```
<!-- /only -->

<!-- only: srl -->
| Part | Meaning |
|---|---|
| `condition` | a jq expression on the event as JSON; here one value, by its full name |
| `actions: [page]` | what to run when it holds, by name |
| `name: page` | gnmic 0.49 wants the action's own name inside it too: without it the output doesn't start (in the capture: `failed to init output`, `action type "http" missing name field`) |
| `body` | a Go template; `.Input` is the event, its `Tags` the path's keys and the target |
| `endsAt` in the past | tells Alertmanager the alert has ended: resolved |
<!-- /only -->
<!-- only: frr -->
**What happened.** In this lab's dispatch runs (recorded test runs of the lab), r1's page came 47.75 s and 42.19 s after the pull.
<!-- /only -->

<!-- only: srl -->
Why the second trigger? Without it, the alert gnmic posts has no end, so Alertmanager keeps it firing for `resolve_timeout`, 5 minutes by default, and the same alert posted again by a second pull in that time is no news: no new page. An alert pushed from outside Prometheus has to be ended by whoever pushed it.
<!-- /only -->
<!-- only: frr -->
There are two pages, in fact, if you look closely: `r1 peer=10.0.12.1` and `r2 peer=10.0.12.0`, since both ends lost the session and each end's frr_exporter said so. In the first run r2's page came first, 32.8 s after the pull, and r1's 15 s later: Prometheus scrapes each target at its own offset inside the interval, so r2's frr_exporter happened to be asked sooner. They're in two groups (`group_by: [alertname, router]`), each with its own `group_wait`.
<!-- /only -->

<!-- only: srl -->
Pull the link for 10 seconds, from `r1`, then read the pages:
<!-- /only -->
<!-- only: frr -->
A few seconds after `restore`, the session is back (FRR reconnects within seconds once the link is up), and the next scrape and evaluation resolve the alert. The pager then gets `resolved` for each, because the webhook has `send_resolved: true`.
<!-- /only -->

<!-- only: srl -->
```bash on:r1
ip link set eth1 down; sleep 10; ip link set eth1 up
```
<!-- /only -->
<!-- only: frr -->
Add up the waits. With the link pulled at a random moment, the next scrape is on average half an interval away (7.5 s), the next evaluation another 7.5 s, and `group_wait` adds its full 30 s, because it starts when the group does. Most of the time to the page was Alertmanager waiting on purpose.
<!-- /only -->

<!-- only: srl -->
```bash on:collector
pages
```
<!-- /only -->
<!-- only: frr -->
```show
title: "After the pull: what moves, and when"
text: "The same 20-second pull at three scrape intervals, set with the Runs tab's levers in a dispatch capture. The router noticed at once; every second after that is the pipeline."
simplifies: "Each total is one run, after Task 3 (rules every 5 s) with group_wait set to 0 s; where the pull lands inside each interval moves it by up to an interval."
scene:
  type: lanes
  from: "tel-events-frr dispatch capture 20261224-181721 (Mac), wait-page on r1, Dec 24"
  lanes: [{t15: "15 s scrape"}, {t5: "5 s scrape"}, {t1: "1 s scrape"}]
  slots: [{pull: "link pulled"}, {scr: "next scrape"}, {page: "page received"}]
simulate:
  - caption: "r1 eth2 down. bgpd resets the session at once; nothing outside r1 knows yet."
    pins: {now: pull}
  - caption: "At a 15-second scrape the wait for the next scrape dominates: 9.03 s to the page in that run. At 5 s and 1 s: 5.46 s and 4.83 s."
    pins: {now: page}
    mark: {t15.page: {text: "9.03 s", tone: warn}, t5.page: {text: "5.46 s", tone: ok}, t1.page: {text: "4.83 s", tone: ok}}
  - caption: "Below 5 s, a faster scrape helped little: the rules still ran every 5 s, Task 3's interval, so the next evaluation became the wait."
    pins: {now: page}
    mark: {t1.scr: {text: "rules every 5 s", tone: info}}
```
<!-- /only -->

<!-- only: srl -->
The firing line looks like this one, from the capture's first pull in Part 3 (sent at 07:03:54.622 UTC):

```text
07:03:55.681 firing LinkDownGNMI interface=ethernet-1/2 source=srl1
```

The page arrived 1.06 seconds after the pull, 1 second of it Alertmanager's `group_wait`. (In the same capture, the 10-second pull made right after Task 2 paged only the `resolved` line, with no `firing`.) A `resolved` line for the same alert follows when the link is back and srl1 sends `up`.

```show
title: "After the pull: what moves, and when"
text: "After Task 2: Alertmanager's notifications to the pager hook stay inside the collector, so watch the cause instead: srl1's on-change update crossing the telemetry link when you pull r1's eth1."
live:
  link: collector:eth1
  filter: tcp port 57400
  label: on-change
  color: "#c92a2a"
simulate:
  - caption: "r1's eth1 goes down. On the other end, srl1's ethernet-1/2 goes oper-state down."
    links: {r1:eth1: down}
  - caption: "srl1 doesn't wait for a sample: its on-change update crosses its telemetry link to gnmic on the collector at once."
    send: [{path: [srl1, collector], label: oper-state down, color: "#c92a2a"}]
  - caption: "gnmic's link-down trigger posts an alert to Alertmanager. Alertmanager waits its 1 s group_wait, then sends the page. In the capture the page came 1.06 s after the pull, all inside the collector."
    ports: {collector:eth1: {text: LinkDownGNMI firing, tone: bad}}
  - caption: "r1's eth1 comes back, srl1 sends up, and the link-up trigger posts the same alert with an endsAt in the past: the pager gets resolved."
    links: {r1:eth1: up}
    send: [{path: [srl1, collector], label: oper-state up, color: "#2b8a3e"}]
    ports: {collector:eth1: {text: resolved, tone: ok}}
```

```quiz
question: "You delete the link-up trigger and pull the link twice, 2 minutes apart. What reaches the pager?"
choices:
  - text: "One firing page, and nothing for the second pull"
    correct: true
    why: "Without endsAt, Alertmanager keeps the alert firing for resolve_timeout, 5 minutes by default. The second post is the same alert, still firing, so there's no news to send."
  - text: "A firing page for each pull"
    why: "Each pull posts the same labels, so it's the same alert. Alertmanager only notifies when a group's alerts change, and this one never ended."
  - text: "A firing page, then a resolved page when the link comes back"
    why: "Nobody tells Alertmanager the link is back: that was the link-up trigger's job. Alertmanager resolves the alert on its own only after resolve_timeout."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "With a 15 s scrape, 15 s evaluation and group_wait 30 s, what's the longest the page can take after a link fails (ignoring the time to send it)?"
choices:
  - text: "30 seconds"
    why: "That's group_wait alone; the scrape and the evaluation come first."
  - text: "About 60 seconds"
    correct: true
    why: "Up to 15 s to the next scrape, up to 15 s to the next evaluation, then the full 30 s of group_wait."
  - text: "15 seconds"
    why: "That's one interval; there are two, plus group_wait."
```
<!-- /only -->

## Part 3 — Scrape and evaluate every 5 seconds

<!-- only: srl -->
`r1` dropped its BGP session with `srl1` at the same moment: by default FRR resets a directly connected external session as soon as the interface goes down, without waiting for the hold timer, the time BGP allows between messages from a neighbor ([RFC 4271 §4.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.2); `bgp fast-external-failover`, [FRR BGP](https://docs.frrouting.org/en/latest/bgp.html)). frr_exporter's `frr_bgp_peer_state` says 1 for Established and 0 for down. A Prometheus rule can page on it, at the next scrape and the next evaluation.
<!-- /only -->
<!-- only: frr -->
Each wait can be shortened, and each has a price. **Task 3.** Scrape frr_exporter every 5 seconds, evaluate the BGP rules every 5 seconds, and wait 5 seconds in Alertmanager instead of 30:
<!-- /only -->

<!-- only: srl -->
**Task 3.** Scrape `r1`'s frr_exporter every 5 seconds, evaluate a rule every 5 seconds, and pull the link again, for 20 seconds:
<!-- /only -->
<!-- only: frr -->
1. In `/etc/prometheus/prometheus.yml`, under `- job_name: frr`, add `scrape_interval: 5s` and `scrape_timeout: 5s`.
2. In `/etc/prometheus/rules/bgp.yml`, give the group an interval: under `- name: bgp`, add `interval: 5s` at the same indent as `rules:`.
3. Run `promtool check rules /etc/prometheus/rules/bgp.yml && reload-prom`.
4. In `/etc/alertmanager/alertmanager.yml`, set `group_wait: 5s`, and run `reload-am` (it checks the file with `amtool check-config` first, where amtool is installed).
<!-- /only -->

<!-- only: srl -->
```bash on:collector
cat > /etc/prometheus/scrape.d/r1.yml <<'YML'
scrape_configs:
  - job_name: r1-node
    scrape_interval: 15s
    static_configs: [{targets: ["172.16.3.1:9100"], labels: {source: r1}}]
  - job_name: r1-frr
    scrape_interval: 5s
    static_configs: [{targets: ["172.16.3.1:9342"], labels: {source: r1}}]
YML
cat > /etc/prometheus/rules.d/frr.yml <<'YML'
groups:
  - name: frr
    interval: 5s
    rules:
      - alert: BgpPeerDownFRR
        expr: frr_bgp_peer_state{job="r1-frr"} == 0
        annotations:
          summary: "r1's BGP session with {{ $labels.peer }} is down"
YML
prom-reload
```
<!-- /only -->
<!-- only: frr -->
Then pull again and time it:
<!-- /only -->

<!-- only: srl -->
Wait until `prom 'frr_bgp_peer_state'` shows both peers at 1 again (after Part 2's pull, BGP took 13 seconds to come back in the capture), then:
<!-- /only -->
<!-- only: frr -->
```sh on:r1
t=$(python3 -c 'import time; print(time.time())'); pull eth2
wait-page BGPPeerDown 10.0.12.1 "$t"
restore eth2
```
<!-- /only -->

<!-- only: srl -->
```bash on:r1
ip link set eth1 down; sleep 20; ip link set eth1 up
```
<!-- /only -->
<!-- only: frr -->
**What happened.** In the dispatch runs the page came 9.85 s and 9.98 s after the pull, against 42 to 48 s before, and r1's and r2's pages arrived within a millisecond of each other. What each change cost:
<!-- /only -->

<!-- only: srl -->
```bash on:collector
pages | tail -4
```
<!-- /only -->
<!-- only: frr -->
| Change | Cost |
|---|---|
| scrape every 5 s | three times the samples for the frr job (12 scrapes a minute instead of 4), and more of frr_exporter's work on each router: in a capture of this lab (run 20261224-222938), its processor time on r1 went from 0.067 to 0.109 seconds per minute |
| rules every 5 s | three times the rule evaluations; cheap for one rule, not for thousands |
| `group_wait: 5s` | less time for related alerts to join one page: if r1 loses both sessions a few seconds apart, the second may come as its own page after `group_interval` |
<!-- /only -->

<!-- only: srl -->
From the dispatch capture, three pulls with these settings, seconds from the time printed on r1 before the pull to each page's arrival in `pages`:
<!-- /only -->
<!-- only: frr -->
```show
title: From the pull to the page
text: "Each wait shrinks to 5 s: the next scrape, the next evaluation, group_wait."
simplifies: "The bars are each wait's longest; on average the first two are half as long."
scene:
  type: table
  from: "tel-events-frr, the settings before and after Task 3"
  refs: {}
tables:
  "The waits on the way to a page":
    columns: [wait, set by, before, after Task 3]
    rows:
      - [next scrape of frr_exporter, the frr job's scrape_interval, "up to 15 s", "up to 5 s"]
      - [next rule evaluation, the group's interval, "up to 15 s", "up to 5 s"]
      - [Alertmanager's group_wait, the route, "30 s", "5 s"]
simulate:
  - caption: "Before Task 3, group_wait is the biggest wait, and it doesn't depend on when the link fails: it's always the full 30 s."
    mark: {"The waits on the way to a page": {"Alertmanager's group_wait": {before: warn}}}
  - caption: "After Task 3 no wait is longer than 5 s. The worst case falls from about 60 s to about 15 s."
    mark: {"The waits on the way to a page": {"next scrape of frr_exporter": {"after Task 3": ok}, "next rule evaluation": {"after Task 3": ok}, "Alertmanager's group_wait": {"after Task 3": ok}}}
```
<!-- /only -->

<!-- only: srl -->
| Pull | gNMI page (srl1) | FRR page (r1) |
|---|---|---|
| 1 | 1.06 s | 2.35 s |
| 2 | 1.03 s | 4.80 s |
| 3 | 1.03 s | 6.75 s |

The FRR page waits for three things in turn: the next scrape (up to 5 s), the next evaluation of the rule (up to 5 s more, on its own clock), then `group_wait`. 2.4 to 6.8 seconds here; with Prometheus's default 1-minute scrape and evaluation, up to two minutes.

**See it in Runs.** Open the Runs tab: each run pulls `r1`'s eth1 at 5 seconds and puts it back at 25, and times both pages from the pull. The lever sets `r1-frr`'s scrape interval and the rule group's interval together, to 15, 5 or 1 second. Pin a run at 15 s and compare it with 1 s. The gNMI page shouldn't move; the FRR page should.

```show
title: "From the pull to the page"
text: "Step through one pull, as the dispatch capture timed it: srl1 pushes, r1 waits to be asked."
simplifies: "Times from this lab's dispatch capture (pull 1 of Part 3); the Runs tab measures your own."
scene: {type: table, from: "tel-lab-events dispatch capture 20261224-222855 (Mac), pull 1 of Part 3, Dec 24"}
tables:
  "after the pull":
    columns: [time, srl1 (gNMI), r1 (scraped)]
    rows:
      - ["+0.02 s", "oper-state down, pushed", "session down, nobody asks"]
      - ["+1.06 s", "page", "waiting for the scrape"]
      - ["+2.35 s", "", "page"]
simulate:
  - caption: "Both routers know at once. srl1 sends the change; r1 holds it until Prometheus scrapes."
    mark: {"after the pull": {"+0.02 s": {"srl1 (gNMI)": ok, "r1 (scraped)": warn}}}
  - caption: "gnmic's trigger posts to Alertmanager, which waits its 1-second group_wait and pages."
    mark: {"after the pull": {"+1.06 s": {"srl1 (gNMI)": ok}}}
  - caption: "The scrape found peer_state 0, the next evaluation fired the rule, and Alertmanager paged after its group_wait."
    mark: {"after the pull": {"+2.35 s": {"r1 (scraped)": bad}}}
```

```quiz
question: "With Prometheus's defaults (scrape_interval and evaluation_interval 1 minute, Alertmanager's group_wait 30 s), what is the longest the FRR page could take after r1's session drops?"
choices:
  - text: "About two and a half minutes: up to 1 minute to the scrape, up to 1 more to the evaluation, then 30 s"
    correct: true
    why: "The scrape and the evaluation run on their own clocks, so in the worst case each one has just passed. Then group_wait holds the first notification of the group."
  - text: "About one minute: the rule fires at the scrape"
    why: "The rule doesn't run at the scrape. It runs every evaluation interval, on whatever the last scrape stored."
  - text: "30 seconds: Alertmanager's group_wait is the only wait"
    why: "group_wait is the last wait. Before it, the change has to be scraped and a rule evaluated."
```
<!-- /only -->
<!-- only: frr -->
**Measure it.** Open the **Runs** tab. The levers are the frr job's scrape interval, Alertmanager's `group_wait`, and how long the link stays down (20 s, or a 2-second flap). Each run pulls r1–r2 5 seconds in and watches the pager every second. Try 15 s and 30 s first, then 5 s and 5 s, then 1 s and 0 s. Pin one run to compare the next with it. Which lever moved the page most?
<!-- /only -->

## Part 4 — The flap the gauge didn't see

<!-- only: srl -->
A 2-second **flap** (a link that goes down and comes back) is shorter than the 15 seconds between two scrapes of `r1`'s node_exporter. Its gauge `node_network_carrier` (1 with a carrier, 0 without) is read once per scrape, so a short loss of carrier can fall between two reads and never show.
<!-- /only -->
<!-- only: frr -->
Flap the link for 2 seconds:
<!-- /only -->

<!-- only: srl -->
Counters keep a trace: `node_network_carrier_changes_total` counts every change the kernel saw, so it rises by 2 even if no scrape caught the link down. It says that something happened, and roughly when (between two scrapes), but not how long the link was down. srl1's on-change events, in Part 1, said both, to the millisecond.
<!-- /only -->
<!-- only: frr -->
```sh on:r1
pull eth2; sleep 2; restore eth2
```
<!-- /only -->

<!-- only: srl -->
**Task 4.** Add a rule that pages on the counter, then flap the link for 2 seconds:
<!-- /only -->
<!-- only: frr -->
Wait half a minute, then look at the pager and at what Prometheus kept of r1's session:
<!-- /only -->

<!-- only: srl -->
```bash on:collector
cat > /etc/prometheus/rules.d/flap.yml <<'YML'
groups:
  - name: flap
    rules:
      - alert: LinkFlapFRR
        expr: increase(node_network_carrier_changes_total{job="r1-node", device=~"eth[12]"}[1m]) > 0
        annotations:
          summary: "r1's {{ $labels.device }} lost its carrier at least once in the last minute"
YML
prom-reload
```
<!-- /only -->
<!-- only: frr -->
```sh on:collector
pager-log | tail -4
curl -s --get --data-urlencode 'query=frr_bgp_peer_state{router="r1",peer="10.0.12.1"}[2m]' \
  http://127.0.0.1:9090/api/v1/query | jq -r '.data.result[].values[] | "\(.[0] | strftime("%H:%M:%S"))  \(.[1])"'
```
<!-- /only -->

<!-- only: srl -->
```bash on:r1
ip link set eth1 down; sleep 2; ip link set eth1 up
```
<!-- /only -->
<!-- only: frr -->
The session was down for a few seconds: 2 s of link, then a second or more to reconnect. Whether the gauge saw it depends on whether a scrape landed in those seconds.
<!-- /only -->

<!-- only: srl -->
```bash on:collector
sleep 40; pages | tail -3
prom 'node_network_carrier_changes_total{job="r1-node", device="eth1"}'
```
<!-- /only -->
<!-- only: frr -->
In this lab's dispatch capture (run 20261224-222938), r1's `frr_bgp_peer_state` for 10.0.12.1 read 1 in all eight samples of the 2 minutes around a 2-second pull at a 15-second scrape (06:48:39 to 06:50:24; the pull was 06:49:17.864 to 06:49:19.909): no scrape landed in the gap, and nothing in its history says anything happened.
<!-- /only -->

<!-- only: srl -->
LinkFlapFRR arrives at the 15-second scrape after the flap, plus the evaluation (this group uses the global 15 s): 3.7 seconds after the flap in the capture, a lucky draw, since the scrape and the evaluation can add up to 30 seconds. In the same capture, `min_over_time(node_network_carrier{job="r1-node", device="eth1"}[1m])` stayed 1: no scrape saw the carrier gone.
<!-- /only -->
<!-- only: frr -->
But on r1, `vtysh -c 'show bgp neighbors 10.0.12.1 json' | jq '.[].connectionsDropped'` went up by one, and so did the textfile's `bgp_neighbor_connections_dropped_total`.
<!-- /only -->

<!-- only: srl -->
What the scraped router can't tell you, other tools can, and other modules teach:
<!-- /only -->
<!-- only: frr -->
**Task 4.** Add a second alert, `BGPSessionReset`, on the counter going up, to the same group in `/etc/prometheus/rules/bgp.yml`:
<!-- /only -->

<!-- only: srl -->
- **BGP Monitoring Protocol (BMP)**: FRR's `bgpd` pushes Peer Down and Peer Up as they happen, with the router's own time (`inet-bmp-monitoring`, and `auto-telemetry-frr` catches a 2-second flap with it).
- **Syslog**: FRR logs a neighbor going down as it happens; `obs-logs` carries those lines to a store you can alert on.
<!-- /only -->
<!-- only: frr -->
```yaml
      - alert: BGPSessionReset
        expr: increase(bgp_neighbor_connections_dropped_total[1m]) > 0
        labels: {severity: page}
        annotations:
          summary: "{{ $labels.router }}: BGP session to {{ $labels.peer }} went down and came back"
```
<!-- /only -->

<!-- only: srl -->
```show
title: "A 2-second flap, signal by signal"
text: "What each signal keeps from Task 4's flap of r1's eth1."
simplifies: "What each signal can show, by how it works; the times in your run are your own."
scene: {type: table}
tables:
  "a 2-second flap":
    columns: [signal, what it keeps]
    rows:
      - ["srl1, on change", "down and up, srl1's times"]
      - ["carrier gauge", "likely 1 at both scrapes"]
      - ["carrier changes counter", "+2 at the next scrape"]
simulate:
  - caption: "Push: both edges, timed by the router."
    mark: {"a 2-second flap": {"srl1, on change": {"what it keeps": ok}}}
  - caption: "node_network_carrier, read every 15 s, misses a 2-second dip unless a scrape lands inside it."
    mark: {"a 2-second flap": {"carrier gauge": {"what it keeps": bad}}}
  - caption: "node_network_carrier_changes_total only goes up, so it can't be missed. It tells you that it happened, not when or for how long."
    mark: {"a 2-second flap": {"carrier changes counter": {"what it keeps": warn}}}
```
<!-- /only -->
<!-- only: frr -->
Give the counter a quiet minute after the last flap before you load it: `increase(...[1m])` would still see that drop, and in a dispatch run the new rule fired at its first evaluation for Task 3's pull. Then `promtool check rules` and `reload-prom`, flap again and wait for the page:
<!-- /only -->

<!-- only: srl -->
Pull has one thing push lacks: a target that stops answering shows `up` = 0 at the next scrape. A quiet on-change stream means either "nothing changed" or "the stream is dead", and only gnmic's log says which.
<!-- /only -->
<!-- only: frr -->
```sh on:r1
t=$(python3 -c 'import time; print(time.time())'); pull eth2; sleep 2; restore eth2
wait-page BGPSessionReset 10.0.12.1 "$t"
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "After Task 4's flap, min_over_time(node_network_carrier) stayed 1 and node_network_carrier_changes_total rose. Which signal tells you how long the link was down?"
choices:
  - text: "Neither of r1's: only srl1's on-change events, with srl1's times for down and up"
    correct: true
    why: "The gauge missed the dip between two scrapes, and the counter only says the carrier changed. srl1 pushed both edges, stamped to the millisecond, so their difference is the outage."
  - text: "The counter: it rose by 2, so the link was down for 2 seconds"
    why: "The counter counts changes, not seconds. A 2-second flap and a 14-second one both add 2."
  - text: "The gauge: a min_over_time of 1 means the link was never down"
    why: "The gauge is read once per scrape, 15 s apart. A dip shorter than that can fall between two reads, as this one did."
```
<!-- /only -->
<!-- only: frr -->
**What happened.** The page came 27.49 s after the flap in a dispatch run, and 24.57 s in another (capture 20261224-181721, at a 15 s scrape). The counter can't miss a reset: `connectionsDropped` counts every one, and whenever the textfile is next written and scraped, the count is higher. `increase(...[1m]) > 0` is true for about a minute after each new reset, so the alert fires once and then resolves.

The price: up to two waits more than the gauge's alert (the textfile's 15-second write and the node job's scrape), and the page says only "it went down", not when or for how long.

```show
title: A 2-second flap, signal by signal
text: "A 2-second flap of r1–r2, between two scrapes at 15 s. The gauge read 1 every time; the counter went up by one."
simplifies: "Values from one captured run, read just before the flap and 20 s after the page; which scrapes the flap falls between depends on when it starts."
scene:
  type: table
  from: "tel-events-frr dispatch capture 20261224-222938 (Yoga), 15 s scrape, Dec 24"
  refs: {}
tables:
  "r1's session to r2, as Prometheus saw it":
    columns: [signal, before the flap, after the flap, page]
    rows:
      - [frr_bgp_peer_state, "1", "1", none]
      - [frr_bgp_peer_uptime_seconds, "114", "49", none]
      - [textfile drop counter, "5", "6", "BGPSessionReset, 16.97 s after"]
simulate:
  - caption: "The state gauge: 1 before, 1 after. The session was down only between two scrapes, so the history says it never was."
    mark: {"r1's session to r2, as Prometheus saw it": {frr_bgp_peer_state: {page: bad}}}
  - caption: "The uptime fell from 114 s before the flap to 49 s afterwards: a hint, if a rule looked for it, but a gauge that only falls on a reset."
    mark: {"r1's session to r2, as Prometheus saw it": {frr_bgp_peer_uptime_seconds: {"after the flap": warn}}}
  - caption: "The textfile counter went up by one, and stayed up. increase() over a minute found it: BGPSessionReset paged."
    mark: {"r1's session to r2, as Prometheus saw it": {textfile drop counter: {page: ok}}}
```

```quiz
question: "Why does the BGPSessionReset rule use increase() over 1 minute rather than the counter's value?"
choices:
  - text: "Because the counter is only exported once a minute"
    why: "bgp-textfile writes it every 15 s."
  - text: "Because the counter's value is the total since bgpd started; what's news is that it went up"
    correct: true
    why: "connectionsDropped counts every reset since the neighbor was configured. A rule on the value would fire forever after the first one."
  - text: "Because Alertmanager needs a range"
    why: "Alertmanager only sees alerts, not the expressions behind them."
```
<!-- /only -->

## Implementation notes

<!-- only: srl -->
- **srl1 tells the change itself.** The events subscription is `on-change`: srl1 sends a value when it changes, stamped with its own time, and nothing in between ([gNMI specification](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md) §3.5.1.5.2). In the capture's five timed pulls, srl1 stamped the link down 13 to 24 milliseconds after the pull.
- **Names carry the YANG module.** With `json_ietf`, each value is named like `/srl_nokia-interfaces:interface/oper-state`, and the triggers' jq conditions have to match those names exactly (Part 1).
- **No rule between the event and the page.** gnmic's `http` action posts straight to Alertmanager's API ([gnmic event-trigger](https://gnmic.openconfig.net/user_guide/event_processors/event_trigger/), [Alertmanager alerts API](https://prometheus.io/docs/alerting/latest/alerts_api/)); Prometheus isn't in the path, so only Alertmanager's `group_wait` stands between the change and the page. The link-up trigger sends an `endsAt` in the past to resolve the alert; without it, the alert stays firing for `resolve_timeout`.
- **SR Linux's BGP comes back slower than the link.** In the capture it took 13 seconds to reach Established again after the 2- and 10-second pulls, and 23 seconds after the 20-second ones.
- **On FRR.** `tel-events-frr` has no on-change: every page there waits for a scrape, a rule evaluation and `group_wait`, the path this lab's Part 3 times for `r1`.
<!-- /only -->
<!-- only: frr -->
- **On-change, on SR Linux.** In `tel-lab-events`, the collector subscribes to the session state with `ON_CHANGE` ([gNMI specification §3.5.1.5.2](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md#35152-stream-subscriptions)): the router sends the update when the state changes, with its own timestamp. No scrape interval to wait for, and a flap of any length sends a down and an up. The FRR pipeline needs a counter and a minute of `increase()` for what on-change gets from the change itself. In a dispatch capture of `tel-lab-events` (Mac test machine, Dec 24, 2026, run 20261224-222855; scrape and evaluation 5 s, group_wait 1 s), the gNMI page came 1.03 to 1.06 s after the pull, 1 s of it group_wait, and the frr_exporter page 2.35 to 6.75 s after.
- **The textfile is still a scrape.** `bgp-textfile` runs vtysh every 15 seconds. Making it faster costs vtysh runs on the router: 9 to 13 ms each in a `tel-pipeline-frr` capture with two neighbors, more with more.
- **Not sent twice.** Prometheus keeps resending a firing alert to Alertmanager; Alertmanager deduplicates it and pages again only after `repeat_interval`.
- **Clocks.** The pager writes the time it received each page; `pull` and `wait-page` read the same clock, because the lab's containers share one host. Across real machines, compare times only with synchronized clocks.
<!-- /only -->

## Summary

<!-- only: srl -->
- An on-change subscription sends every value once, then only changes, each with the router's time of the change. It is quiet while nothing happens.
- You turned srl1's link state into a page without a rule in between: gnmic's trigger posts straight to Alertmanager, and the page came about 1 second after the pull, nearly all of it Alertmanager's group wait.
- An alert pushed from outside Prometheus has to be ended by whoever pushed it, or it stays firing for 5 minutes by default and a second failure in that time pages nobody.
- A page from a scraped router waits for the next scrape, then the next rule evaluation, then the group wait: 2.4 to 6.8 seconds here, with both intervals at 5 seconds.
- SR Linux took 13 to 23 seconds to bring BGP back after the link returned, so a BGP alert outlasts the link failure.
- A gauge read once per scrape can miss a 2-second flap. A counter of carrier changes keeps the evidence, but not when it happened or for how long.
- Only srl1's on-change events gave both edges of the flap, so only they say how long the link was down.
- A quiet on-change stream means either that nothing changed or that the stream is dead; a scraped target that stops answering shows it at the next scrape.
<!-- /only -->
<!-- only: frr -->
- FRR resets an external BGP session as soon as its interface goes down, but nothing outside the router knows until the next scrape.
- Three waits stand between the failure and the page: the next scrape, the next rule evaluation, and Alertmanager's group wait. The first two depend on when the link fails; the group wait is always its full length.
- With 15-second intervals and a 30-second group wait, the worst case is about 60 seconds. You measured the page, cut every wait to 5 seconds, and in the test runs it dropped from between 42 and 48 seconds to about 10.
- Each cut has a price: more samples and more work on the router, more rule evaluations, or less grouping of related alerts.
- The group wait is deliberate: it holds the first alert so that one page can carry its neighbors.
- A state gauge says only what is true when it is read, so a session that drops and returns between two scrapes leaves no trace in it.
- You caught that flap with a counter of dropped sessions. It can't miss a reset, but it says neither when it happened nor for how long.
- A router with on-change gNMI sends the change itself, with its own timestamp, so no scrape or rule evaluation stands in the way.
<!-- /only -->

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
<!-- only: srl -->
| On-change subscription | One that sends each value once, then again only when it changes | Concepts for this lab |
| Target-defined mode | The router picks on-change or sampling for each leaf | Concepts for this lab |
| Event trigger | A gnmic processor that runs an action when a condition holds | Concepts for this lab |
| Action | What a trigger runs, here a web request to Alertmanager | Concepts for this lab |
| Alert rule | An expression Prometheus evaluates on a clock, and that fires when it is true | Concepts for this lab |
<!-- /only -->
<!-- only: frr -->
| Alerting rule | An expression Prometheus evaluates on a clock, and that fires when it is true | Concepts for this lab |
<!-- /only -->
| Evaluation interval | How often Prometheus runs its rules | Concepts for this lab |
<!-- only: frr -->
| Pending phase | The time an expression must stay true before the alert fires, if the rule sets one | Concepts for this lab |
<!-- /only -->
| Group wait | How long Alertmanager holds a new group's first notification so others can join it | Concepts for this lab |
<!-- only: srl -->
| Resolve timeout | How long an alert without an end stays firing, 5 minutes by default | Concepts for this lab |
| Webhook | A web address that Alertmanager sends each notification to | Concepts for this lab |
| Flap | A link that goes down and comes back | Part 4 |
<!-- /only -->
<!-- only: frr -->
| Group interval | The wait before a notification about changes to a group | Concepts for this lab |
| Repeat interval | The wait before the same page is sent again | Concepts for this lab |
| Gauge | A value that says what is true when it is read | Concepts for this lab |
| Counter | A count that only rises, so whenever it is read it still holds the evidence | Concepts for this lab |
| Flap | A session that goes down and comes back | Scenario |
| Webhook | A web address Alertmanager sends each notification to | Part 1 |
<!-- /only -->

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check tel-lab-events
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check tel-events-frr
```
<!-- /only -->

## Security lens

<!-- only: srl -->
- **Alertmanager's API takes alerts from anyone who can reach it.** Here it listens on 127.0.0.1 only, so only programs on `collector` can post. On a shared network, a stranger who reaches port 9093 can page your on-call team at 3 a.m., or post a resolution that silences a real alert.
- **A page is only as good as its labels.** The trigger copies `source` and `interface` from the event. Check what a template puts into an alert before trusting it to route pages: a wrong label sends the page to the wrong team, or groups it away.
- **The flap counter is a defense too.** A link that keeps flapping can be a failing optic or someone unplugging a cable. `increase(...carrier_changes_total[...])` catches flaps that every gauge misses.
<!-- /only -->
<!-- only: frr -->
- **Alertmanager's application programming interface (API) takes alerts from anyone who can reach it.** Here it listens on every address of `collector`, port 9093, with no login. A stranger who reaches it can page your on-call team at 3 a.m., or post a resolution that hides a real alert ([Alertmanager alerts API](https://prometheus.io/docs/alerting/latest/alerts_api/)). Let only Prometheus and the team's own hosts reach it.
- **Who may edit the rules decides what pages.** `/etc/prometheus/rules/bgp.yml` is the whole of the team's BGP alerting, and `health: ok` only says a rule's expression ran, not that it matches what you meant (Part 1). Keep the rule files editable by the monitoring team only, and review every change to them as you would a change to the routers.
- **The reset counter is a defense too.** A session that keeps resetting can be a failing link or someone pulling a cable. `BGPSessionReset` on `increase()` catches flaps that the state gauge misses between scrapes (Part 4).
<!-- /only -->

## Further consideration

<!-- only: srl -->
1. The gNMI page depends on gnmic being up. What would you add so that a dead events collector is itself a page?
2. The FRR page waits for the scrape and then the evaluation. Which of the two could you shorten without scraping `r1` more often, and what does it cost Prometheus?
3. BGP took 13 to 23 seconds to come back after the link did, in the capture. Which side's timer decides that here, and would you want the page to stay on until then?
<!-- /only -->
<!-- only: frr -->
1. The team's pager rings for sessions that are already back. Would you add `for: 30s` to BGPPeerDown? What would it do to the 2-second flap and to a real outage?
2. `group_wait: 5s` and both ends' pages: would you rather group by `alertname` alone? What would the engineer lose?
3. frr_exporter could be scraped every second. What would that cost on a router with 500 sessions, and is the textfile counter still needed then?
4. Which of this lab's settings would you change if the routers were 2,000 miles from the collector?
<!-- /only -->

## Reference

<!-- only: srl -->
- [gNMI specification](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md): §3.5.1.5.2, on-change subscriptions, the initial updates and target-defined mode (Concepts, Part 1); §7, revision history, v0.2.2 (Introduction).
- [gnmic event-trigger](https://gnmic.openconfig.net/user_guide/event_processors/event_trigger/) and [actions](https://gnmic.openconfig.net/user_guide/actions/actions/): conditions in jq, http actions, templates (Part 2).
- [Alertmanager alerts API](https://prometheus.io/docs/alerting/latest/alerts_api/): `labels`, `startsAt`, `endsAt` (Part 2).
- [Alertmanager configuration](https://prometheus.io/docs/alerting/latest/configuration/): `group_wait` (30 s), `group_interval`, `repeat_interval`, `resolve_timeout` (5 m), webhook receivers (Parts 2 and 3).
- [Prometheus alerting rules](https://prometheus.io/docs/prometheus/latest/configuration/alerting_rules/) (also: rules are not a full notification solution; keeping an alert firing against flapping, Concepts) and [configuration](https://prometheus.io/docs/prometheus/latest/configuration/configuration/): `for`, `evaluation_interval` (1 m), a group's `interval` (Part 3).
- [Alertmanager overview](https://prometheus.io/docs/alerting/latest/alertmanager/): grouping, and why: the network-partition example (Concepts).
- [frr_exporter](https://github.com/tynany/frr_exporter): BGP peer state (Part 3).
- [FRR BGP](https://docs.frrouting.org/en/latest/bgp.html): `bgp fast-external-failover` (Part 3).
- [RFC 4271](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.2): §4.2, the hold time between successive KEEPALIVE or UPDATE messages (Part 3).
- [jq](https://jqlang.github.io/jq/): a command-line JSON processor (Concepts).
- [node_exporter](https://github.com/prometheus/node_exporter): the netclass collector's carrier metrics (Part 4).
- [RFC 7854](https://www.rfc-editor.org/rfc/rfc7854.html): BMP's Peer Down and Peer Up notifications (Part 4).
<!-- /only -->
<!-- only: frr -->
- [FRR BGP: fast-external-failover](https://docs.frrouting.org/en/latest/bgp.html#clicmd-bgp-fast-external-failover): eBGP sessions reset when the interface goes down (Concepts)
- [RFC 4271](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.2): §4.2, the hold time between successive KEEPALIVE or UPDATE messages (Concepts).
- [frr_exporter](https://github.com/tynany/frr_exporter#bgp): `frr_bgp_peer_state` and the BGP collector's other metrics (Concepts, Part 1)
- [Prometheus alerting rules](https://prometheus.io/docs/prometheus/latest/configuration/alerting_rules/): `expr`, `for`, `labels`, `annotations` (Parts 1 and 4); rules are not a full notification solution, and keeping an alert firing against flapping (Concepts)
- [Alertmanager overview](https://prometheus.io/docs/alerting/latest/alertmanager/): grouping, and why: the network-partition example (Concepts)
- [Prometheus recording and alerting rule groups](https://prometheus.io/docs/prometheus/latest/configuration/recording_rules/#rule_group): a group's `interval` (Part 3)
- [Alertmanager configuration](https://prometheus.io/docs/alerting/latest/configuration/#route): `group_by`, `group_wait`, `group_interval`, `repeat_interval` and their defaults, `webhook_config` (Concepts, Parts 1 and 3)
- [Prometheus functions: increase()](https://prometheus.io/docs/prometheus/latest/querying/functions/#increase) (Part 4)
- [node_exporter textfile collector](https://github.com/prometheus/node_exporter#textfile-collector) (Part 4)
- [gNMI specification §3.5.1.5.2](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md#35152-stream-subscriptions): `ON_CHANGE` subscriptions (Before you start, Implementation notes); §7, revision history, v0.2.2 (Introduction)
- [Alertmanager alerts API](https://prometheus.io/docs/alerting/latest/alerts_api/): who can post an alert (Security lens)
- Measured in a dispatch capture of `tel-lab-events` (run 20261224-222855), on its own topology: the gNMI and frr_exporter pages (Implementation notes)
- Measured in this lab's topology: in dispatch captures on Dec 24, 2026 (run 20261224-181721 on the Mac test machine, run 20261224-222938 on the Linux test laptop), pull to page 9.03 s, 5.46 s and 4.83 s at 15, 5 and 1 s scrapes (rules every 5 s, group_wait 0 s), frr_exporter's processor time at 15 s and 5 s scrapes (0.067 and 0.109 s a minute), the 2-second flap missed by the gauge (uptime 114 to 49 s, drop counter 5 to 6) and paged by the counter 16.97 s and 24.57 s after; in dispatch runs on the Mac test machine (runs 20261224-005910 and 20261224-031135), the pages after Task 2 (47.75 s, 42.19 s; r2 32.8 s), Task 3 (9.85 s, 9.98 s) and Task 4 (27.49 s), and the flap seen by r2's gauge and not r1's at a 5 s scrape; in a dispatch capture on Dec 25, 2026 (run 20261225-122435-obs-cur-b-2, Linux test laptop), Part 1's six session states, each 1, and the loaded rule's `health: ok`, `state: inactive`
<!-- /only -->
- [RFC 3416 §4.2.6](https://www.rfc-editor.org/rfc/rfc3416.html#section-4.2.6): the SNMPv2-Trap-PDU, a notification that an event has occurred (Introduction)
