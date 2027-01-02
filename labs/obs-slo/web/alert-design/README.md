# One failure, one page: routes, grouping and inhibition

## Introduction

**Recap.** `slo-primer` tells this module's story: measure what users feel as a Service Level Indicator (SLI), set a Service Level Objective (SLO) for it, and page only when its error budget burns too fast, as Google's Site Reliability Engineering (SRE) books advise. `slo-web-burn` showed which faults send the SLO's page and which only its ticket.

**The problem: one failure, several alerts.** A network has cause alerts too, such as a link that goes down or a Border Gateway Protocol (BGP) session that drops, and each of them is true. Added beside the SLO alerts without a plan, one failure sends several messages, and the primer's alert fatigue follows. Alertmanager's routes, grouping and inhibition are how one failure becomes one page.

**Where it came from: symptoms and causes.** The author of the SRE book's monitoring chapter, Rob Ewaschuk, is also the source Prometheus's own alerting advice points to: its practices page recommends his essay "My Philosophy on Alerting", based on his observations at Google ([Prometheus: alerting practices](https://prometheus.io/docs/practices/alerting/)).

**Where this lab fits.** This is the last of four steps in the `slo-web` series, after `slo-web-burn`. `slo-troubleshooting`, the module's last lab, starts from the network as this lab leaves it.

## Before you start

- `slo-web-burn`: the Service Level Objective (SLO)'s page and ticket, and what each fault sends.
- `auto-observability-alerts`: Alertmanager's routes, `group_by`, `group_wait` and silences.
- `slo-primer`: symptoms against causes, alert fatigue and runbooks.
- Basic Border Gateway Protocol (BGP): a session between two routers, over which they exchange routes. When the link between them is cut, the session drops.

## Scenario

The SLO alerts work. Now the network team wants its own alerts too: a link that goes down, a BGP session that drops. Each is true and useful, and together with the SLO they would wake the on-call engineer three times for one pulled cable.

In this lab you add those alerts with a runbook link in every alert, shape Alertmanager's tree so alerts are routed by severity and grouped by service, test it with `amtool config routes test` (amtool is Alertmanager's command-line tool), then teach it that a link down explains the rest. One cable, one page.

| Node | Role | Interfaces |
|---|---|---|
| `r1`, `r2`, `r3` | FRRouting (FRR), Autonomous System (AS) 65001, 65002, 65003; `node_exporter` and `frr_exporter` on each loopback | path A r1–r3, path B r2–r3 |
| `probe1`, `probe2` | blackbox_exporter at site A and site B | eth1 to their routers, eth2 out of band to monitor |
| `web1` | nginx, the service | eth1 192.168.3.10/24 |
| `monitor` | Prometheus, Alertmanager, Grafana, `pager`, runbooks on port 8080 | eth3 192.168.30.10/24 → r3 |

Task 1's solution also takes off the light loss `slo-web-burn` left on path B. If you are continuing from that lab, do it yourself on `r2`: `tc qdisc del dev eth1 root`.

## Concepts for this lab

**Symptoms page, causes explain.** The Site Reliability Engineering (SRE) book separates *what* is broken, the symptom, from *why*, the cause ([Monitoring Distributed Systems](https://sre.google/sre-book/monitoring-distributed-systems/)). The SLO alert is a symptom: `web1`'s users at one site fail. LinkDown and BGPPeerDown are causes. The same chapter asks that every page be actionable and need a person's judgment. One cable pulled should give the engineer one message that names the cable, and the other two only as context.

**Alertmanager's tree.** Prometheus splits alerting in two: its alerting rules decide that an alert fires and send it to Alertmanager, and Alertmanager does the rest, silencing, inhibition, aggregation and sending the notifications ([Prometheus: alerting overview](https://prometheus.io/docs/alerting/latest/overview/)).

So everything in this lab after Part 1 happens in Alertmanager, without changing a rule. Every alert enters at the root route and goes down the first child route whose matchers (conditions on the alert's labels) fit; the route it ends on picks the receiver, the place its messages are sent ([Alertmanager configuration](https://prometheus.io/docs/alerting/latest/configuration/)). Three timers shape the messages:

| Setting | Meaning | Default |
|---|---|---|
| `group_by` | the labels that make alerts one group, and so one message | — |
| `group_wait` | how long a new group waits before its first message, so the rest of a failure's alerts can join | 30 s |
| `group_interval` | how long before a message about new alerts in a group already sent | 5 min |
| `repeat_interval` | how long before a message is sent again for alerts that still fire | 4 h |

**Inhibition.** An inhibition rule mutes alerts that match `target_matchers` while an alert that matches `source_matchers` fires, if both have the same values for the labels in `equal` ([Alertmanager configuration](https://prometheus.io/docs/alerting/latest/configuration/)). It is checked when a message goes out, which is why `group_wait` matters: the cause has to be firing by then.

**A runbook link in every alert.** A page at 3 a.m. should say what it means and what to check first. The usual place is an annotation, `runbook_url`, which Alertmanager passes on with the alert. `monitor` serves this lab's three runbooks on port 8080 (the **Runbooks** button): `link-down.html`, `bgp-peer-down.html` and `web1-availability.html`.

**Which alerts see what.** When `r2 eth1` goes down, `r2` can't be reached any more: `monitor` scrapes it through path B. So LinkDown and BGPPeerDown come from `r3`'s side: `r3 eth2` loses its carrier (`node_network_up` 0), and `r3`'s session to `r2` drops (`frr_bgp_peer_state` 0).

## Part 1 — Cause alerts, and a runbook in every alert

**Task 1.** On `monitor`, add the network's alerts:

```bash on:monitor
cat > /etc/prometheus/rules/network.yml <<'YML'
groups:
  - name: network
    rules:
      - alert: LinkDown
        expr: node_network_up{job="node", device=~"eth[1-4]"} == 0
        labels:
          severity: page
          service: web1
        annotations:
          summary: "{{ $labels.router }} {{ $labels.device }} is down"
          runbook_url: "http://monitor:8080/link-down.html"
      - alert: BGPPeerDown
        expr: frr_bgp_peer_state{job="frr"} == 0
        labels:
          severity: page
          service: web1
        annotations:
          summary: "{{ $labels.router }} has lost its BGP session to {{ $labels.peer }}"
          runbook_url: "http://monitor:8080/bgp-peer-down.html"
YML
```

Then give the SLO's alerts the same two things, a `service` label and a runbook: in `/etc/sloth/web1.yml`, under `alerting:`, add

```yaml
      labels:
        service: web1
      annotations:
        summary: "web1's probes are failing faster than the SLO allows"
        runbook_url: "http://monitor:8080/web1-availability.html"
```

and generate and load again:

```bash on:monitor
sloth generate --no-color --default-slo-period=6h --slo-period-windows-path=/etc/sloth/windows \
  -i /etc/sloth/web1.yml -o /etc/prometheus/rules/web1-slo.yml
promtool check rules /etc/prometheus/rules/*.yml && prom-reload
```

Every router interface on web1's paths and every BGP session gets `service: web1`. In this lab every link is on web1's path; a real network would set the label from an inventory of which service uses which link.

```show
title: Three alerts, each with its runbook
text: "After Task 1: the alerting rules Prometheus has loaded, and what each one watches."
simplifies: "Expressions shortened; the two SLO alerts are one name with two severities."
scene:
  type: table
  from: "capture slo-web 2026-12-25, dispatch-logs/20261225-122610-obs-cur-c, /api/v1/rules"
tables:
  "alerting rules":
    columns: [alert, watches, kind, runbook]
    rows:
      - [LinkDown, "node_network_up == 0", cause, link-down.html]
      - [BGPPeerDown, "frr_bgp_peer_state == 0", cause, bgp-peer-down.html]
      - [Web1Availability, "burn rate (page, ticket)", symptom, web1-availability.html]
simulate:
  - caption: "LinkDown reads node_exporter on each router: 1 while an interface is up, 0 when it isn't."
    mark: {"alerting rules": {LinkDown: info}}
  - caption: "BGPPeerDown reads frr_exporter: 1 while a session is Established."
    mark: {"alerting rules": {BGPPeerDown: info}}
  - caption: "Web1Availability is the SLO's. It says what users feel; the other two say why."
    mark: {"alerting rules": {Web1Availability: warn}}
```

**What happened.** Prometheus has three alert names now, with `service=web1` and a `runbook_url` on each. The check asks Prometheus's rule list (`curl -s http://127.0.0.1:9090/api/v1/rules`) for exactly that.

```quiz
question: "Why give LinkDown severity page at all, if the SLO alert already pages for what users feel?"
choices:
  - text: "Because it names the cause: one message that says which cable is down is faster to act on than one that says users at site B fail"
    correct: true
    why: "With inhibition, LinkDown is the one page and the SLO alert is held back as a consequence. Without the SLO alert, though, a fault with no cause alert (a light loss) would go unseen."
  - text: "Every alert should page"
    why: "That is the road to alert fatigue. Most cause alerts should be tickets or dashboard lines."
  - text: "Alertmanager can only inhibit pages"
    why: "Inhibition works on any alert. The point is which message reaches the engineer."
```

## Part 2 — Route by severity, group by service

**Why group by service.** A pulled cable raises LinkDown, BGPPeerDown and Web1Availability within seconds of each other, with three different names. Grouped by `alertname`, as the tree is now, they are three groups and three messages. Grouped by `service`, they are one group and one message. `group_wait: 10s` holds the group's first message for 10 seconds, long enough for the slower alerts (the routers are scraped every 5 s) to arrive.

**Task 2.** Write the tree, check it and load it:

```bash on:monitor
cat > /etc/alertmanager/alertmanager.yml <<'YML'
route:
  receiver: ticket-queue
  group_by: [service]
  group_wait: 10s
  group_interval: 30s
  repeat_interval: 1h
  routes:
    - matchers: ['severity="page"']
      receiver: oncall-phone
receivers:
  - name: oncall-phone
    webhook_configs: [{url: "http://127.0.0.1:9099/page", send_resolved: true}]
  - name: ticket-queue
    webhook_configs: [{url: "http://127.0.0.1:9099/ticket", send_resolved: true}]
YML
am-reload
```

Now test the tree without sending anything. `amtool config routes test` takes a set of labels and prints the receiver an alert with them would reach ([Alertmanager](https://github.com/prometheus/alertmanager)):

```bash on:monitor
amtool config routes show --config.file=/etc/alertmanager/alertmanager.yml
amtool config routes test --config.file=/etc/alertmanager/alertmanager.yml severity=page service=web1
amtool config routes test --config.file=/etc/alertmanager/alertmanager.yml severity=ticket service=web1
amtool config routes test --config.file=/etc/alertmanager/alertmanager.yml --tree --verify.receivers=oncall-phone severity=page service=web1
```

```show
title: amtool config routes test
text: "Task 2 on monitor: the tree, then three sets of labels walked down it."
simplifies: "The config file's path is shortened to … in the commands; the output is as amtool printed it."
scene: {type: terminal, host: "root@monitor", prompt: "#", from: "capture slo-web 2026-12-25, dispatch-logs/20261225-122610-obs-cur-c, amtool 0.27.0"}
simulate:
  - caption: "The tree: the root route sends to the ticket queue; one child takes severity=page to the on-call phone."
    run:
      cmd: "amtool config routes show --config.file=/etc/alertmanager/alertmanager.yml"
      out: |
        Routing tree:
        .
        └── default-route  receiver: ticket-queue
            └── {severity="page"}  receiver: oncall-phone
      hl: {oncall-phone: bad, ticket-queue: warn}
  - caption: "A page for web1 goes down the child route to the phone."
    run:
      cmd: "amtool config routes test --config.file=… severity=page service=web1"
      out: |
        oncall-phone
      hl: {oncall-phone: bad}
  - caption: "A ticket matches no child, so it stays at the root: the ticket queue."
    run:
      cmd: "amtool config routes test --config.file=… severity=ticket service=web1"
      out: |
        ticket-queue
      hl: {ticket-queue: warn}
  - caption: "With --verify.receivers, amtool exits with an error if the receiver isn't the one you expect: a test you can run in a pipeline before every change."
    run:
      cmd: "amtool config routes test … --tree --verify.receivers=oncall-phone severity=page service=web1"
      out: |
        Matching routes:
        .
        └── default-route
            └── {severity="page"}  receiver: oncall-phone


        oncall-phone
      hl: {oncall-phone: ok}
```

**What happened.** Alertmanager loaded a tree that sorts by one label, `severity`, and groups by another, `service`. `amtool` walked label sets through the file on disk, the same way Alertmanager walks real alerts, without any alert being raised.

```quiz
question: "An alert arrives with severity=critical (a typo for page). Where does it go?"
choices:
  - text: "The ticket queue: no child route matches, so it stays at the root"
    correct: true
    why: "Routes fall back to their parent's receiver. A test with amtool for every severity your rules use catches this before a real page goes to the wrong place."
  - text: "Nowhere: Alertmanager drops alerts that match no route"
    why: "The root route matches every alert; it is the catch-all."
  - text: "The on-call phone, because critical sounds urgent"
    why: "Matchers compare text exactly. critical isn't page."
```

## Part 3 — Inhibition: the cause speaks for the rest

**Task 3.** Add the inhibition rule to the end of `/etc/alertmanager/alertmanager.yml`, load it, and mark the log once nothing fires (`prom 'ALERTS'` empty; what `slo-web-burn` left in the windows can take a few minutes to leave them):

```yaml
inhibit_rules:
  - source_matchers: ['alertname="LinkDown"']
    target_matchers: ['alertname=~"BGPPeerDown|Web1Availability"']
    equal: [service]
```

```bash on:monitor
am-reload
pages mark pull
```

Then pull path B's cable: in the topology, pull the `r2–r3` link, or on `r2`:

```bash on:r2
ip link set eth1 down
```

Wait a minute and plug it back in (`ip link set eth1 up`). On `monitor`, `pages since pull`, and while it is down, `amtool alert query --alertmanager.url=http://127.0.0.1:9093 --inhibited` (or Alertmanager's page, **Open Alertmanager**).

The **Runs** tab repeats this with **Inhibition** on or off: each run pulls `r2–r3` for 40 seconds and counts what `pager` got. Pin a run with it on, then run with it off.

```show
title: One pulled cable, three alerts, one page
text: "Step through what Alertmanager did with the three alerts from one pull of r2–r3, measured on this lab."
simplifies: "One pull, 5 seconds after the mark; pager keeps whole seconds, Alertmanager's startsAt milliseconds. The alerts' labels shortened."
scene:
  type: table
  from: "capture slo-web 2026-12-25, dispatch-logs/20261224-233935-build-obs-area"
tables:
  "Alertmanager":
    columns: [alert, source, state, sent]
    rows:
      - [LinkDown, "r3 eth2", active, "page, 16.9 s after the mark"]
      - [BGPPeerDown, "r3 → 10.0.23.0", "suppressed (inhibited)", "no"]
      - ["Web1Availability, page", "both sites' probes", "suppressed (inhibited)", "no"]
simulate:
  - caption: "About 2 seconds after the pull, LinkDown and BGPPeerDown both start (startsAt 08:55:28.8; the pull came just after 08:55:27). Their group (service=web1) waits for group_wait, 10 s, before its first message."
    mark: {"Alertmanager": {LinkDown: bad, BGPPeerDown: warn}}
  - caption: "The SLO's page starts 2.2 seconds after them: site B's probes fail, and its 15-second window passes 6 % while the 3-minute one still holds the solution's own pull of two minutes before. It joins the same group."
    mark: {"Alertmanager": {"Web1Availability, page": warn}}
  - caption: "When the message goes out, LinkDown fires and has service=web1, so the other two are inhibited: one page, naming the cable, with its runbook."
    mark: {"Alertmanager": {LinkDown: ok}}
```

**What happened.** Measured on this lab (capture slo-web 2026-12-25, dispatch-logs/20261224-233935-build-obs-area), with inhibition on, `pager` got one page, LinkDown, 16.9 seconds after the mark (the cable came out about 5 seconds after it); BGPPeerDown and the SLO's page were **suppressed**, with `inhibitedBy` pointing at LinkDown, for as long as LinkDown fired.

With it off (the Runs tab's **Off**, or `am-inhibit off`), the next pull sent one message with all three, 18.4 seconds after its mark. One cable either way; the difference is what the engineer has to read before acting.

When the cable went back in, LinkDown and BGPPeerDown resolved, and in the same second the SLO's page fired, no longer inhibited, and resolved 30 seconds later: inhibition only lasts while its source fires.

```quiz
question: "Path B loses 30 % of its packets, but no cable is pulled. Which alerts reach the on-call phone?"
choices:
  - text: "Web1Availability's page: there is no LinkDown to inhibit it, and the error ratio is over the page thresholds"
    correct: true
    why: "That's why the symptom alert stays: inhibition only removes it when a cause explains it. Loss on a link that stays up has no cause alert here."
  - text: "None: the inhibition rule silences web1's alerts"
    why: "Only while a LinkDown with service=web1 fires."
  - text: "LinkDown, because packets are lost"
    why: "LinkDown watches node_network_up, the interface's state. A lossy link is up."
```

## Implementation notes

- Inhibition with `equal: [service]` is coarse: a link down anywhere on web1's paths silences web1's SLO page, even one on path A while path B is failing. A real network labels each alert with its path or site and adds that to `equal`.
- `amtool config routes test` reads the file you give it; the check reads what Alertmanager has loaded, from its `/api/v2/status`. Test the file, then load it.
- With inhibition off, the three alerts still went out as one message, because they share `service=web1`. Grouping and inhibition are separate tools: one decides how many messages, the other what is in them.

## Security lens

- **What an attacker could do:** an inhibition rule is a standing silence for whatever its source names. Someone who can raise a LinkDown alert, by posting it to Alertmanager's Application Programming Interface (API), mutes web1's real SLO pages.
- **How you'd notice:** `amtool alert query --inhibited` lists every suppressed alert and what inhibits it; a LinkDown that the router itself doesn't show (`ip link show` on `r3`) is a finding.
- **How you'd stop it:** let only Prometheus reach Alertmanager's API (here it listens on 127.0.0.1), and keep inhibition rules narrow, with `equal` labels that tie a cause to the alerts it really explains.
- **Runbook links are trusted:** whoever can edit a runbook decides what the on-call engineer types at 3 a.m. Keep runbooks in version control, with review.

## Summary

- You added two cause alerts beside the SLO's symptom alert, gave every alert a runbook link, and got one page from one pulled cable.
- Prometheus decides that an alert fires. Alertmanager decides who hears about it, when, and in how many messages.
- Route by severity, and group by service, so that one failure's alerts share one message. An alert that matches no child route stays at the root's receiver.
- The group wait gives a failure's other alerts time to arrive before the first message goes out.
- An inhibition rule mutes the consequences only while the cause fires, and only when the labels it names are equal.
- Keep the symptom alert: a lossy link that stays up has no cause alert here, and only the SLO sees it.
- Test the tree with amtool before you load it. No alert has to be raised.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Root route | The top of Alertmanager's tree, which every alert enters and which catches what no child route matches | Concepts for this lab |
| Matcher | A condition on an alert's labels | Concepts for this lab |
| Receiver | The place a route's messages are sent | Concepts for this lab |
| Grouping | Putting alerts that share chosen labels into one message | Part 2 — Route by severity, group by service |
| Group wait | How long a new group waits before its first message | Concepts for this lab |
| Inhibition | Muting target alerts while a source alert fires with the same values for chosen labels | Concepts for this lab |
| Cause alert | An alert that says why, such as a link down or a lost BGP session | Concepts for this lab |
| Symptom alert | An alert that says what users feel; here the SLO's | Concepts for this lab |
| Runbook link | An annotation holding the address of the alert's runbook | Concepts for this lab |

## Verify

```console
labctl check slo-web-alert-design
```

## Further consideration

1. LinkDown now pages. Should it, or should it be a ticket that is only shown as the reason inside the SLO's page? What would that need from Alertmanager's message?
2. A planned change on path B would raise all three alerts. Would you use a silence, an inhibition rule, or neither, and why?

## Reference

- [Alertmanager configuration](https://prometheus.io/docs/alerting/latest/configuration/): routes, `group_by`, `group_wait`, `group_interval`, `repeat_interval`, inhibit rules, webhook receivers, `amtool check-config` (all Parts).
- [Alertmanager](https://github.com/prometheus/alertmanager): `amtool config routes test` and `--verify.receivers` (Part 2).
- [Google SRE book, Monitoring Distributed Systems](https://sre.google/sre-book/monitoring-distributed-systems/): symptoms against causes, actionable pages (Concepts).
- [Prometheus alerting rules](https://prometheus.io/docs/prometheus/latest/configuration/alerting_rules/): labels and annotations, templating with `$labels` (Part 1).
- [Prometheus: alerting practices](https://prometheus.io/docs/practices/alerting/): based on Rob Ewaschuk's "My Philosophy on Alerting" (Introduction).
- [Prometheus: alerting overview](https://prometheus.io/docs/alerting/latest/overview/): alerting rules in Prometheus, notifications in Alertmanager (Concepts).
