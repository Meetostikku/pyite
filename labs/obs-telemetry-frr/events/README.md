# From a pulled link to a page: alerts on scraped BGP state

## Introduction

**Where the story starts.** The module's reading, `tel-primer`, tells where streaming telemetry came from, and the first two labs of this series built a pipeline into Prometheus (`tel-lab-pipeline`) and measured what its interval can see of a burst (`tel-lab-compare`). Both were about counters, numbers read on a schedule. This lab is about states: a link or a session that is up one moment and down the next.

**The problem this lab solves.** A counter can wait for the next reading; a failure can't. When a link goes down, the engineer on call should be paged within seconds, and each step between the router and the pager can add a wait. The older answer in the Simple Network Management Protocol (SNMP) is a trap, a notification the device sends to say that an event has occurred (Request for Comments (RFC) 3416, [§4.2.6](https://www.rfc-editor.org/rfc/rfc3416.html#section-4.2.6)). The streaming answer is an **on-change** subscription in the gRPC Network Management Interface (gNMI): the router sends a value when it changes, with its own timestamp, and nothing while nothing happens. A router that can only be scraped, such as FRRouting (FRR), is read on the collector's schedule instead.

**Where on-change came from.** An on-change subscription sends a full copy of the current values first, and then only changes. That requirement was spelled out in version 0.2.2 of the gNMI specification, of March 7, 2017, which added "clarifications" of on-change subscriptions and the initial sync ([gNMI specification](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md), revision history).

**Where this lab fits.** This is the last of three labs in the `tel-lab` series, in the Observability area's telemetry module. You pull a link, time how long each pipeline takes to page, and see what a pulled pipeline misses. After it, `tel-troubleshooting` closes the module.

## Before you start

**This is the FRR version of `tel-lab-events`.** FRRouting (FRR) has no gRPC Network Management Interface (gNMI) server, so there is no **on-change subscription** here: nothing on the router tells the collector "this session just went down". What an FRR-only learner can't see in this lab: a router pushing a state change the moment it happens, with the **router's own timestamp** on it, and a **subscription** that keeps doing so without being asked again.

Here every change waits for the next scrape, and carries the collector's time. The SR Linux version, `tel-lab-events`, pages from an on-change gNMI subscription on the same kind of failure; this lab ends by comparing the two.

- `tel-pipeline-frr`: frr_exporter, node_exporter and the textfile collector on these routers, and the `router` label. Its `bgp-textfile` script comes back here in Part 4.
- `tel-compare-frr`: why a sample interval longer than an event can't show the event.
- `auto-observability-alerts`: alerting rules, `for:`, and what Alertmanager does with an alert.

## Scenario

The team pages on Border Gateway Protocol (BGP) sessions going down. The pager rings, the engineer looks, and the session is already back. The next week a session **flaps** (goes down and comes back) twice in a minute, and the pager stays silent. The team wants to know two things: how long does it take, today, from a link failing to the pager ringing? And what does the pipeline miss?

The network is `tel-pipeline-frr`'s: three FRR routers, each in its own autonomous system (AS), with external BGP (eBGP) sessions between them, `cli1` behind `r1`, `srv1` behind `r2`, and `collector` behind `r3`. Every router runs frr_exporter and node_exporter (network and textfile collectors only), and `bgp-textfile` writes each session's established and dropped counts every 15 seconds. On `collector`, Prometheus scrapes both exporters every 15 seconds and sends alerts to Alertmanager, which sends every alert to `pager`: a stand-in for a paging service that writes each page it receives, with the time, to `/var/log/pager.jsonl`.

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| r1 | FRR, AS 65001; node_exporter :9100, frr_exporter :9342 | 10.255.0.1 | eth1 192.168.11.1/24 → cli1, eth2 10.0.12.0/31 → r2, eth3 10.0.13.0/31 → r3 |
| r2 | FRR, AS 65002; the same | 10.255.0.2 | eth1 192.168.22.1/24 → srv1, eth2 10.0.12.1/31 → r1, eth3 10.0.23.0/31 → r3 |
| r3 | FRR, AS 65003; the same | 10.255.0.3 | eth1 10.0.13.1/31 → r1, eth2 10.0.23.1/31 → r2, eth3 192.168.100.1/24 → collector |
| cli1, srv1 | hosts | | eth1 192.168.11.10/24, 192.168.22.10/24 |
| collector | Prometheus 2.52 (:9090), Alertmanager 0.27 (:9093), pager (:9099), Grafana 11.0 (:3000) | | eth1 192.168.100.10/24 |

You'll fail one link, r1–r2, from r1's side, with the lab's `pull eth2` and `restore eth2`: they take the interface down or up and print the time to the millisecond.

## Concepts for this lab

**A state, a scrape, a rule, a route.** Four things stand between a session going down and a page:

1. **FRR notices.** When an interface to an eBGP neighbor goes down, bgpd resets the session at once instead of waiting for its hold timer, the time BGP allows between messages from a neighbor (Request for Comments (RFC) [4271 §4.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.2)): `bgp fast-external-failover`, on by default ([FRR BGP](https://docs.frrouting.org/en/latest/bgp.html#clicmd-bgp-fast-external-failover)).
2. **The next scrape.** frr_exporter reports `frr_bgp_peer_state`: 1 when the session is Established, 0 when it isn't ([frr_exporter](https://github.com/tynany/frr_exporter#bgp)). Prometheus only learns the new value when it next scrapes: up to one scrape interval later.
3. **The next rule evaluation.** Prometheus evaluates alerting rules on its own clock, every `evaluation_interval` (or the rule group's `interval`). An alert with no `for:` fires at the first evaluation that finds the expression true; with `for: 1m`, it waits a minute of true evaluations first ([alerting rules](https://prometheus.io/docs/prometheus/latest/configuration/alerting_rules/)).
4. **Alertmanager's route.** It has three waits ([Alertmanager configuration](https://prometheus.io/docs/alerting/latest/configuration/#route)):
   - `group_wait` (30 seconds by default): a firing alert that starts a new group waits this long before its first notification, so other alerts of the same group can join it.
   - `group_interval` (5 minutes by default): the wait before a notification about changes to the group.
   - `repeat_interval` (4 hours): the wait before the same page is sent again.

So the worst case at today's settings is a scrape interval, plus an evaluation interval, plus `group_wait`: 15 + 15 + 30 seconds, about a minute. The average is less, because the failure lands somewhere inside each interval.

**Why a rule and a page are two programs, and why the page waits.** Prometheus's documentation draws the line itself: alerting rules are good at working out what is broken right now, but they are "not a fully-fledged notification solution", so the notifying is left to Alertmanager ([alerting rules](https://prometheus.io/docs/prometheus/latest/configuration/alerting_rules/)).

Alertmanager's own reason for grouping is an outage: when a network partition leaves many service instances unable to reach a database and each instance alerts on its own, hundreds of alerts can fire at once, and the person on call wants a single page that still says which instances were hit ([Alertmanager](https://prometheus.io/docs/alerting/latest/alertmanager/), "Grouping"). Its group wait is the price of that page: the first alert of a group is held so its neighbors can join it.

The same rules page also offers a setting that keeps an alert firing for a while after its condition was last met, which it says can prevent flapping alerts (alerts that fire, resolve and fire again). That cuts repeat pages; it doesn't make a flap that no scrape saw visible.

**State against a count.** A gauge says what is true when it is read. If a session goes down and comes back between two scrapes, every scrape sees 1, and the gauge holds no trace. A counter that counts the downs keeps the evidence: whenever it is read, it is higher than before. FRR keeps such counts per neighbor (`connectionsEstablished`, `connectionsDropped` in `show bgp neighbors json`), but frr_exporter 1.12 doesn't export them, which is why `tel-pipeline-frr` added `bgp-textfile`. On gNMI the router would send the change itself, on change, with its timestamp, however short it was.

## Part 1 — Watching the state

Look at the state first. Every session, from both ends:

```sh on:collector
prom 'frr_bgp_peer_state'
```

Six lines, each 1: three sessions, each seen from both routers. Now the rule.

**Task 1.** Write the rule file `/etc/prometheus/rules/bgp.yml` with one alert, `BGPPeerDown`, on a session whose state is 0:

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

| Line | Meaning |
|---|---|
| `expr: frr_bgp_peer_state == 0` | every series that is 0 at this evaluation becomes one alert, with that series' labels: `router`, `peer`, `peer_as` and the rest |
| no `for:` | fire at the first evaluation that finds it, without waiting |
| `labels: {severity: page}` | a label added to the alert, for Alertmanager to route on |
| `annotations` | text for the person paged, filled from the series' labels |

The `prometheus.yml` already has `rule_files: ['/etc/prometheus/rules/*.yml']` and an `alerting` section pointing at Alertmanager on 127.0.0.1:9093. Look at Alertmanager's route in `/etc/alertmanager/alertmanager.yml`: one receiver, `pager`, a webhook (a web address Alertmanager sends each notification to) at `http://127.0.0.1:9099/`, with `group_by: [alertname, router]` and `group_wait: 30s`. `group_interval` is 10 seconds instead of the default 5 minutes, so that a second page in this lab doesn't wait 5 minutes.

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

**What happened.** Prometheus loaded the rule; `curl -s http://127.0.0.1:9090/api/v1/rules | jq '.data.groups[].rules[] | {name, health, state}'` shows it with `health: ok` and `state: inactive`. "ok" means the expression evaluated without an error, not that it is the expression you meant. The second ticket of `tel-troubleshooting-frr` comes back to that.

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

## Part 2 — Pull the link and time the page

**Task 2.** Pull r1–r2 on r1's side. `pull` prints the time; `wait-page` watches the pager and says how long the page took:

```sh on:r1
t=$(python3 -c 'import time; print(time.time())'); pull eth2
wait-page BGPPeerDown 10.0.12.1 "$t"
```

While you wait, look at the session from r1 (`vtysh -c 'show bgp summary'`: 10.0.12.1 is no longer Established) and at the alert in Prometheus: [open Prometheus](web:collector:9090) and its **Alerts** page, where BGPPeerDown goes from inactive to firing; then [open Alertmanager](web:collector:9093), where it sits during `group_wait`. When the page has arrived, look at the pager's log, and put the link back:

```sh on:collector
pager-log
```

```sh on:r1
restore eth2
```

**What happened.** In this lab's dispatch runs (recorded test runs of the lab), r1's page came 47.75 s and 42.19 s after the pull.

There are two pages, in fact, if you look closely: `r1 peer=10.0.12.1` and `r2 peer=10.0.12.0`, since both ends lost the session and each end's frr_exporter said so. In the first run r2's page came first, 32.8 s after the pull, and r1's 15 s later: Prometheus scrapes each target at its own offset inside the interval, so r2's frr_exporter happened to be asked sooner. They're in two groups (`group_by: [alertname, router]`), each with its own `group_wait`.

A few seconds after `restore`, the session is back (FRR reconnects within seconds once the link is up), and the next scrape and evaluation resolve the alert. The pager then gets `resolved` for each, because the webhook has `send_resolved: true`.

Add up the waits. With the link pulled at a random moment, the next scrape is on average half an interval away (7.5 s), the next evaluation another 7.5 s, and `group_wait` adds its full 30 s, because it starts when the group does. Most of the time to the page was Alertmanager waiting on purpose.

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

## Part 3 — Scrape and evaluate every 5 seconds

Each wait can be shortened, and each has a price. **Task 3.** Scrape frr_exporter every 5 seconds, evaluate the BGP rules every 5 seconds, and wait 5 seconds in Alertmanager instead of 30:

1. In `/etc/prometheus/prometheus.yml`, under `- job_name: frr`, add `scrape_interval: 5s` and `scrape_timeout: 5s`.
2. In `/etc/prometheus/rules/bgp.yml`, give the group an interval: under `- name: bgp`, add `interval: 5s` at the same indent as `rules:`.
3. Run `promtool check rules /etc/prometheus/rules/bgp.yml && reload-prom`.
4. In `/etc/alertmanager/alertmanager.yml`, set `group_wait: 5s`, and run `reload-am` (it checks the file with `amtool check-config` first, where amtool is installed).

Then pull again and time it:

```sh on:r1
t=$(python3 -c 'import time; print(time.time())'); pull eth2
wait-page BGPPeerDown 10.0.12.1 "$t"
restore eth2
```

**What happened.** In the dispatch runs the page came 9.85 s and 9.98 s after the pull, against 42 to 48 s before, and r1's and r2's pages arrived within a millisecond of each other. What each change cost:

| Change | Cost |
|---|---|
| scrape every 5 s | three times the samples for the frr job (12 scrapes a minute instead of 4), and more of frr_exporter's work on each router: in a capture of this lab (run 20261224-222938), its processor time on r1 went from 0.067 to 0.109 seconds per minute |
| rules every 5 s | three times the rule evaluations; cheap for one rule, not for thousands |
| `group_wait: 5s` | less time for related alerts to join one page: if r1 loses both sessions a few seconds apart, the second may come as its own page after `group_interval` |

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

**Measure it.** Open the **Runs** tab. The levers are the frr job's scrape interval, Alertmanager's `group_wait`, and how long the link stays down (20 s, or a 2-second flap). Each run pulls r1–r2 5 seconds in and watches the pager every second. Try 15 s and 30 s first, then 5 s and 5 s, then 1 s and 0 s. Pin one run to compare the next with it. Which lever moved the page most?

## Part 4 — The flap the gauge didn't see

Flap the link for 2 seconds:

```sh on:r1
pull eth2; sleep 2; restore eth2
```

Wait half a minute, then look at the pager and at what Prometheus kept of r1's session:

```sh on:collector
pager-log | tail -4
curl -s --get --data-urlencode 'query=frr_bgp_peer_state{router="r1",peer="10.0.12.1"}[2m]' \
  http://127.0.0.1:9090/api/v1/query | jq -r '.data.result[].values[] | "\(.[0] | strftime("%H:%M:%S"))  \(.[1])"'
```

The session was down for a few seconds: 2 s of link, then a second or more to reconnect. Whether the gauge saw it depends on whether a scrape landed in those seconds.

In this lab's dispatch capture (run 20261224-222938), r1's `frr_bgp_peer_state` for 10.0.12.1 read 1 in all eight samples of the 2 minutes around a 2-second pull at a 15-second scrape (06:48:39 to 06:50:24; the pull was 06:49:17.864 to 06:49:19.909): no scrape landed in the gap, and nothing in its history says anything happened.

But on r1, `vtysh -c 'show bgp neighbors 10.0.12.1 json' | jq '.[].connectionsDropped'` went up by one, and so did the textfile's `bgp_neighbor_connections_dropped_total`.

**Task 4.** Add a second alert, `BGPSessionReset`, on the counter going up, to the same group in `/etc/prometheus/rules/bgp.yml`:

```yaml
      - alert: BGPSessionReset
        expr: increase(bgp_neighbor_connections_dropped_total[1m]) > 0
        labels: {severity: page}
        annotations:
          summary: "{{ $labels.router }}: BGP session to {{ $labels.peer }} went down and came back"
```

Give the counter a quiet minute after the last flap before you load it: `increase(...[1m])` would still see that drop, and in a dispatch run the new rule fired at its first evaluation for Task 3's pull. Then `promtool check rules` and `reload-prom`, flap again and wait for the page:

```sh on:r1
t=$(python3 -c 'import time; print(time.time())'); pull eth2; sleep 2; restore eth2
wait-page BGPSessionReset 10.0.12.1 "$t"
```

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

## Implementation notes

- **On-change, on SR Linux.** In `tel-lab-events`, the collector subscribes to the session state with `ON_CHANGE` ([gNMI specification §3.5.1.5.2](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md#35152-stream-subscriptions)): the router sends the update when the state changes, with its own timestamp. No scrape interval to wait for, and a flap of any length sends a down and an up. The FRR pipeline needs a counter and a minute of `increase()` for what on-change gets from the change itself. In a dispatch capture of `tel-lab-events` (Mac test machine, Dec 24, 2026, run 20261224-222855; scrape and evaluation 5 s, group_wait 1 s), the gNMI page came 1.03 to 1.06 s after the pull, 1 s of it group_wait, and the frr_exporter page 2.35 to 6.75 s after.
- **The textfile is still a scrape.** `bgp-textfile` runs vtysh every 15 seconds. Making it faster costs vtysh runs on the router: 9 to 13 ms each in a `tel-pipeline-frr` capture with two neighbors, more with more.
- **Not sent twice.** Prometheus keeps resending a firing alert to Alertmanager; Alertmanager deduplicates it and pages again only after `repeat_interval`.
- **Clocks.** The pager writes the time it received each page; `pull` and `wait-page` read the same clock, because the lab's containers share one host. Across real machines, compare times only with synchronized clocks.

## Summary

- FRR resets an external BGP session as soon as its interface goes down, but nothing outside the router knows until the next scrape.
- Three waits stand between the failure and the page: the next scrape, the next rule evaluation, and Alertmanager's group wait. The first two depend on when the link fails; the group wait is always its full length.
- With 15-second intervals and a 30-second group wait, the worst case is about 60 seconds. You measured the page, cut every wait to 5 seconds, and in the test runs it dropped from between 42 and 48 seconds to about 10.
- Each cut has a price: more samples and more work on the router, more rule evaluations, or less grouping of related alerts.
- The group wait is deliberate: it holds the first alert so that one page can carry its neighbors.
- A state gauge says only what is true when it is read, so a session that drops and returns between two scrapes leaves no trace in it.
- You caught that flap with a counter of dropped sessions. It can't miss a reset, but it says neither when it happened nor for how long.
- A router with on-change gNMI sends the change itself, with its own timestamp, so no scrape or rule evaluation stands in the way.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Alerting rule | An expression Prometheus evaluates on a clock, and that fires when it is true | Concepts for this lab |
| Evaluation interval | How often Prometheus runs its rules | Concepts for this lab |
| Pending phase | The time an expression must stay true before the alert fires, if the rule sets one | Concepts for this lab |
| Group wait | How long Alertmanager holds a new group's first notification so others can join it | Concepts for this lab |
| Group interval | The wait before a notification about changes to a group | Concepts for this lab |
| Repeat interval | The wait before the same page is sent again | Concepts for this lab |
| Gauge | A value that says what is true when it is read | Concepts for this lab |
| Counter | A count that only rises, so whenever it is read it still holds the evidence | Concepts for this lab |
| Flap | A session that goes down and comes back | Scenario |
| Webhook | A web address Alertmanager sends each notification to | Part 1 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check tel-events-frr
```

## Security lens

- **Alertmanager's application programming interface (API) takes alerts from anyone who can reach it.** Here it listens on every address of `collector`, port 9093, with no login. A stranger who reaches it can page your on-call team at 3 a.m., or post a resolution that hides a real alert ([Alertmanager alerts API](https://prometheus.io/docs/alerting/latest/alerts_api/)). Let only Prometheus and the team's own hosts reach it.
- **Who may edit the rules decides what pages.** `/etc/prometheus/rules/bgp.yml` is the whole of the team's BGP alerting, and `health: ok` only says a rule's expression ran, not that it matches what you meant (Part 1). Keep the rule files editable by the monitoring team only, and review every change to them as you would a change to the routers.
- **The reset counter is a defense too.** A session that keeps resetting can be a failing link or someone pulling a cable. `BGPSessionReset` on `increase()` catches flaps that the state gauge misses between scrapes (Part 4).

## Further consideration

1. The team's pager rings for sessions that are already back. Would you add `for: 30s` to BGPPeerDown? What would it do to the 2-second flap and to a real outage?
2. `group_wait: 5s` and both ends' pages: would you rather group by `alertname` alone? What would the engineer lose?
3. frr_exporter could be scraped every second. What would that cost on a router with 500 sessions, and is the textfile counter still needed then?
4. Which of this lab's settings would you change if the routers were 2,000 miles from the collector?

## Reference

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
- [RFC 3416 §4.2.6](https://www.rfc-editor.org/rfc/rfc3416.html#section-4.2.6): the SNMPv2-Trap-PDU, a notification that an event has occurred (Introduction)
