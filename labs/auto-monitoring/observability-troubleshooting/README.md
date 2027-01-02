# Monitoring troubleshooting

## Introduction

**What this lab is about.** A monitoring stack is a chain of programs: exporters, Prometheus,
Alertmanager and Grafana, each passing numbers to the next. When one link in that chain is wrong, the
result is often silence rather than an error: a graph with a gap, a router missing from a list, a page
that never arrives. Troubleshooting monitoring means asking each part, in order, what it saw.

**Where it came from.** The `auto-observability-primer` lesson tells how Prometheus, Alertmanager and
Grafana came to be, and the labs of the Observability with Prometheus and Grafana series build the
stack this lab uses.

**Where this lab fits.** This is the last lab of the module, after `auto-observability-scale` and
`auto-observability-capacity`. It uses the stack from `auto-observability-stack` through
`auto-observability-alerts` and teaches no new mechanism: three tickets, each solved with a method for
finding which part of the stack to ask.

## Before you start

- `auto-observability-stack`, `auto-observability-promql`: scrape targets and `up`, `rate()`, and recording
  rules.
- `auto-observability-exporter`, `auto-observability-dashboards`, `auto-observability-alerts`: r1's FRR
  exporter, the provisioned Routers dashboard, alerting rules, Alertmanager and the pager.
- No new mechanism is taught here. The Concepts give a method for finding which part of the stack to ask.

## Scenario

The monitoring stack you built in the series has run for a few weeks. During the week of Dec 14 the team made
a few changes to it, each reviewed and each looking harmless. Now three tickets are waiting. Each comes from
someone who saw a symptom, not a cause. Find the cause by asking each part of the stack what it saw, fix it
with the smallest change, and confirm the fix the way the person who filed the ticket would.

| Node | Role | Address |
|---|---|---|
| `monitor` | Prometheus 2.52 (`:9090`), Alertmanager 0.27 (`:9093`), Grafana 11.0 (`:3000`), the pager (`:9099`, log `/var/log/pager.jsonl`) | `eth1` `192.168.1.10/24` |
| `r1` | FRRouting (FRR) router, `node_exporter` on `10.255.0.1:9100`, FRR exporter on `:9500` | loopback `10.255.0.1` |
| `r2` | FRR router, `node_exporter` with r2's Open Shortest Path First (OSPF) textfile | loopback `10.255.0.2` |
| `r3` | FRR router, `node_exporter` | loopback `10.255.0.3` |

The routers run OSPF and internal Border Gateway Protocol (BGP) in autonomous
system 65000. Prometheus scrapes every 5 seconds. `prom QUERY` on monitor asks Prometheus and prints each
answer as labels and a value; `gapi PATH` calls Grafana's application programming interface (API). On each
router, `exporterctl status|restart` manages `node_exporter` with the settings in
`/etc/default/node_exporter`.

> **What's real here.** Prometheus, Alertmanager, Grafana, node_exporter and FRR are the real programs. The
> pager is a small program that writes every notification it receives to its log; its lines from before
> today were written when the lab started.

## Concepts for this lab

### A method for a monitoring problem

A number travels a long way before anyone sees it: exporter, scrape, storage, rule, query, panel, alert,
route, receiver. Guessing at the end of that chain, by restarting Grafana or rewriting a dashboard panel, wastes
time when the break is four hops upstream. Because Prometheus and Alertmanager expose their own internal
state at several points along it, one question can often rule out half the chain.

When the end of that chain looks wrong, walk it from the start:

1. **Reproduce the symptom** where the person saw it: the panel, the missing page.
2. **Ask Prometheus first.** It records whether each scrape worked (`up`, the target's last error), and it
   answers the exact query a panel or a rule uses.
3. **Split the chain in two**: is the raw metric there? Then the fault is in what is done with it (a rule, a
   query, a route). Is it missing? Then the fault is at the scrape or the exporter.
4. **Ask the far end**: the exporter's own page, the process and what it listens on, Alertmanager's view of
   an alert and its log.
5. **Fix it, then prove it** with real data: a fresh scrape, a query with values, a real outage paged.

### Separating detection from delivery

Alerting splits into two independent halves: Prometheus evaluates rules against stored metrics to decide
*whether* an alert should fire, and Alertmanager receives firing alerts to decide *who* gets notified and
*how*. The Prometheus alerting overview describes this split: alerting rules in Prometheus send alerts to an
Alertmanager, which then manages them, including silencing, inhibition, aggregation and sending out
notifications ([Prometheus: Alerting overview](https://prometheus.io/docs/alerting/latest/overview/)).

So an alert can be seen at two places, and which one shows it tells you which half you are
asking about.

### Where each answer lives

Each component records its own view of the pipeline, so picking the right diagnostic command narrows the
fault without changing anything on the system:

| Question | Where to ask |
|---|---|
| Is every target scraped, and why not | **Prometheus scrape targets**, or `/api/v1/targets` |
| What does an exporter publish | `curl http://ADDRESS:PORT/metrics` from monitor |
| What does a process listen on | `ss -ltnp` on the router |
| Does a query return anything | `prom 'QUERY'` on monitor, or Prometheus's web page |
| Which rules Prometheus loaded, and their last result | `/api/v1/rules` |
| Which alerts are pending or firing | **Alerts in Prometheus**, or `/api/v1/alerts` |
| What Alertmanager holds, and where it sends it | `amtool alert query`, `amtool config routes show`, `amtool config routes test LABELS` (each with `--alertmanager.url=http://127.0.0.1:9093`) |
| Whether notifications worked | `/var/log/alertmanager.log`, and `alertmanager_notifications_failed_total` on `:9093/metrics` |
| What reached a person | `/var/log/pager.jsonl` |

### "No data" and "zero" are different answers

A query that matches no series returns *nothing*, and Grafana draws "No data". A query that matches a series
whose value is 0 returns 0, and Grafana draws a flat line. The first says the question found nothing to
answer: either no series matched the selector, or the series went stale past Prometheus's five-minute lookback
window ([Prometheus: Querying basics](https://prometheus.io/docs/prometheus/latest/querying/basics/)). The second says the system reported
an actual measurement of zero. Telling them apart is half of every graph problem.

## Part 1 — Ticket 1: r3 vanished

> **Ticket.** "Since Friday r3 is missing from every graph on the Routers dashboard. r3 itself is fine:
> OSPF and BGP are up, and it forwards traffic. — network operations"

### Where to look

Start with Prometheus's record of the scrape, then ask r3's exporter yourself:

```bash on:monitor
curl -s http://127.0.0.1:9090/api/v1/targets | jq -r '.data.activeTargets[] | "\(.labels.router // "-")  \(.scrapeUrl)  \(.health)  \(.lastError)"'
prom 'up{job="routers"}'
curl -s -m 3 http://10.255.0.3:9100/metrics | head -n 3
```

```show
title: "Live: Prometheus's scrapes to r3"
text: "Live: TCP port 9100 on the r1–r3 link, the way every scrape of r3 travels. Watch what a scrape gets back."
live:
  link: r3:eth1
  filter: tcp port 9100
```

Then look at the exporter from the router's side: is it running, how is it set up, and what does it answer on?

```bash on:r3
exporterctl status
ss -ltnp | grep 9100
cat /etc/default/node_exporter
```

[Open Prometheus](web:monitor:9090) and its **Status → Targets** page shows the same, with the time of the last
scrape.

**Predict.** If r3's exporter weren't running at all, would the target's last error read differently from
what you see?

**Task 1.** Make Prometheus scrape r3's node_exporter again. Test it with **Prometheus scrape targets**.

**What the check confirms.** On monitor, `up{job="routers",router="r3"}` is 1.

## Part 2 — Ticket 2: No data on the traffic panel

> **Ticket.** "The 'Traffic sent per interface' panel has said No data for every router since Wednesday.
> But when I look up node_network_transmit_bytes_total in Explore, the counters are there and climbing.
> — network operations"

### Where to look

Run the panel's query yourself, then walk back to what it is built from:

```bash on:monitor
gapi /api/dashboards/uid/routers | jq -r '.dashboard.panels[] | "\(.title): \(.targets[0].expr)"'
prom 'instance_device:node_network_transmit_bits:rate1m'
prom 'node_network_transmit_bytes_total{router="r1"}'
curl -s http://127.0.0.1:9090/api/v1/rules | jq -r '.data.groups[] | select(.name == "network") | .rules[] | "\(.name)\n  \(.query)\n  health=\(.health) lastError=\(.lastError)"'
```

```show
title: "From counter to panel"
text: Step through the chain behind the traffic panel.
simplifies: "One router and one interface; the rule runs for every series that matches."
simulate:
  - caption: "Every 5 seconds Prometheus scrapes r1's node_exporter and stores one new sample of each byte counter."
    send: [{path: [monitor, r1], label: "GET /metrics", color: "#1c7ed6"}, {path: [r1, monitor], label: "counters", color: "#2b8a3e", at: 0.7}]
  - caption: "Every 5 seconds the recording rule runs its expression over the stored samples and saves the result under the rule's name."
  - caption: "The panel doesn't query the counter: it asks for the recorded series. If the rule saved nothing, there is nothing to draw, and Grafana says No data."
```

Use the **Small traffic** test so the counters move, then run the rule's expression by hand, piece by piece. A range of the raw counter, for example:

```bash on:monitor
prom 'count_over_time(node_network_transmit_bytes_total{router="r1",device="eth1"}[1m])'
```

**Predict.** The rule's health is `ok` and its last error is empty. Is the rule broken?

**Task 2.** Make the recorded traffic series have values again for every router, so the panel draws. Test it
with **Recorded traffic, bits per second** and the dashboard.

**What the check confirms.** On monitor, `instance_device:node_network_transmit_bits:rate1m` has series for
r1, r2 and r3.

## Part 3 — Ticket 3: nobody was paged

> **Ticket.** "Last night r3's BGP session to r1 was down for ten minutes during the provider's work, and
> nobody was paged. The pager got the usual warnings all week, so it works. — on-call lead"

### Where to look

The outage is over, so make one yourself: take r3's session to r1 down for a minute, watch the alert, then
bring it back.

```bash on:r3
vtysh -c 'configure terminal' -c 'router bgp 65000' -c 'neighbor 10.255.0.1 shutdown'
```

```bash on:monitor
watch -n 5 "curl -s http://127.0.0.1:9090/api/v1/alerts | jq -c '.data.alerts[] | {state, alertname: .labels.alertname, peer: .labels.peer}'"
```

Once it fires, follow it into Alertmanager:

```bash on:monitor
A=--alertmanager.url=http://127.0.0.1:9093
amtool $A alert query
amtool $A config routes show
amtool $A config routes test severity=critical alertname=BGPPeerDown
tail -n 8 /var/log/alertmanager.log
tail -n 4 /var/log/pager.jsonl
```

```show
title: "An alert's way to a person"
text: Step through where a firing alert goes after Prometheus.
simplifies: "Alertmanager's grouping and timers are left out."
simulate:
  - caption: "Prometheus evaluates BGPPeerDown every 5 seconds. After 20 seconds of r1 reporting the session down, the alert fires and Prometheus sends it to Alertmanager on monitor."
    send: [{path: [r1, monitor], label: "frr_bgp_peer_up 0", color: "#c92a2a"}]
  - caption: "Alertmanager walks its routing tree with the alert's labels, from the top route down, and stops at the first matching child route."
  - caption: "The route it stops at names one receiver. Alertmanager sends that receiver the notification, and logs and counts whether it worked."
```

Bring the session back when you have seen what you need:

```bash on:r3
vtysh -c 'configure terminal' -c 'router bgp 65000' -c 'no neighbor 10.255.0.1 shutdown'
```

[Open Alertmanager](web:monitor:9093) to see the alert and its labels while it fires.

**Predict.** The warnings reached the pager all week. What do warnings and BGPPeerDown have in common on
their way through Alertmanager, and where can their ways part?

**Task 3.** Make a BGP outage page the on-call phone, then prove it with a real outage: the pager must get
BGPPeerDown firing and then resolved. Test it with **The pager's last pages**.

**What the check confirms.** The pager's log has a BGPPeerDown notification with status firing and one with
status resolved.

## Summary

- A number passes through many hands before anyone sees it: exporter, scrape, storage, rule, query, panel, alert,
  route, receiver. A symptom at the end can come from any of them.
- Reproduce the symptom where the person saw it, then ask Prometheus, which records the result of every scrape and
  answers the same query a panel or a rule uses.
- Split the chain in two with one question: is the raw metric there?
- Whether an alert fires is Prometheus's half; who is told, and how, is Alertmanager's half. Look at both before
  you decide which one to work on.
- "No data" means the question found nothing to answer with. Zero is a real measurement.
- Make the smallest change that fixes the cause, and prove it with real data, the way the person who filed the
  ticket would.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Symptom | What the person who filed the ticket saw, at the end of the chain | A method for a monitoring problem |
| Raw metric | The number as the exporter published it, before any rule or query works on it | A method for a monitoring problem |
| Detection | Prometheus evaluating rules to decide whether an alert should fire | Separating detection from delivery |
| Delivery | Alertmanager deciding who gets notified and how | Separating detection from delivery |
| No data | The answer when a query returns nothing at all | "No data" and "zero" are different answers |
| Lookback window | How far back Prometheus accepts a series' latest sample, five minutes | "No data" and "zero" are different answers |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check auto-observability-troubleshooting
```

## Security lens

- Making an exporter unreachable isn't access control: it hides it from monitoring too. If only the
  monitoring host may scrape, say so in a packet filter on the router, and keep the exporter where
  Prometheus can reach it.
- An exporter's page tells a reader your interfaces, peers and software versions. Keep it on the management
  or loopback addresses, never on an interface facing customers.
- A notification path that fails quietly is worse than one that errors: test the routing tree with `amtool`
  after every change, and alert on `alertmanager_notifications_failed_total`.
- Planned work (ticket 3's provider window) is what silences are for; a silence ends on its own, a disabled
  route doesn't.

## Further consideration

1. Ticket 1's target was down for days and TargetDown paged only as a warning. Should a router that can't
   be scraped be critical? What would that do on a night with many?
2. Ticket 2's rule was healthy and returned nothing. Which alert would have caught a recording rule that
   records no series at all?
3. How would you test the whole chain, exporter to phone, every day without waiting for a real outage?
4. The faults came from three reviewed changes. What would a reviewer have needed to see in each pull
   request to catch it?

## Reference

- [Prometheus: Jobs and instances](https://prometheus.io/docs/concepts/jobs_instances/): `up` is "`0` if the scrape failed" (Ticket 1).
- [node_exporter README](https://github.com/prometheus/node_exporter): port 9100 by default, and its flags (Ticket 1).
- [Prometheus: Querying basics](https://prometheus.io/docs/prometheus/latest/querying/basics/): range vectors, staleness and the 5-minute default lookback period (Concepts, Ticket 2).
- [Prometheus: Alerting overview](https://prometheus.io/docs/alerting/latest/overview/): separation between alert evaluation in Prometheus and notification routing in Alertmanager (Concepts, Ticket 3).
- [Prometheus: Query functions, rate()](https://prometheus.io/docs/prometheus/latest/querying/functions/#rate): "per-second average rate of increase of the time series in the range vector" (Ticket 2).
- [Prometheus: Recording rules](https://prometheus.io/docs/prometheus/latest/configuration/recording_rules/) and [Recording rules practices](https://prometheus.io/docs/practices/rules/): what a rule records, `level:metric:operations` (Ticket 2).
- [Prometheus: HTTP API](https://prometheus.io/docs/prometheus/latest/querying/api/): `/api/v1/targets`, `/api/v1/rules`, `/api/v1/alerts` (Tickets 1–3).
- [Prometheus: Alerting rules](https://prometheus.io/docs/prometheus/latest/configuration/alerting_rules/): `for`, pending and firing (Ticket 3).
- [Alertmanager: Configuration](https://prometheus.io/docs/alerting/latest/configuration/): the routing tree, matchers, `continue`, receivers (Ticket 3).
- [Alertmanager README](https://github.com/prometheus/alertmanager): `amtool config routes test` (Ticket 3).
- [Grafana: Provisioning](https://grafana.com/docs/grafana/latest/administration/provisioning/): dashboards from files (Ticket 2).
