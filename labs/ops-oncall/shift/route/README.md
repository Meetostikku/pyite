# Route the shop's alerts to people: pages, tickets and a rotation

## Introduction

**Where this lab picks up.** `oncall-primer` tells where on-call came from, from the 1949 pager to Google's site
reliability engineering (SRE) books, and `oncall-reading-fatigue` tells why too many pages are a risk and not
just a nuisance. This lab does the first thing a team with a new rotation has to do: decide which alerts reach a
person at all, and which person.

**The problem routing solves.** An alert rule only says that something is wrong. It doesn't say who should hear
about it, or how urgently. If every alert takes the same path, a warning that could wait for morning wakes the
person on call exactly like an outage. Routing fixes that in configuration: each alert is sent, by its labels,
to a page, a ticket or a log.

**Where it came from.** Prometheus split alerting in two on purpose. In its own words, "Alerting with Prometheus
is separated into two parts": the Prometheus servers' alerting rules send alerts to an Alertmanager, and the
Alertmanager manages them, including silencing, inhibition, aggregation and sending out notifications
([Prometheus, Alerting overview](https://prometheus.io/docs/alerting/latest/overview/)). So the question of who
hears an alert lives in one place, Alertmanager's routing tree, apart from the rules. Time in that tree, which
this lab's rotation needs, came years later; `oncall-reading-fatigue` dates the releases.

**Where it's used today.** Routing by severity is the default in common setups, not a lab invention.
kube-prometheus, which packages Prometheus and Alertmanager for monitoring Kubernetes clusters, ships an
Alertmanager configuration whose routing tree sends `severity = critical` to a receiver of its own, `Critical`,
and everything else to `Default` ([kube-prometheus:
`alertmanager-secret.yaml`](https://raw.githubusercontent.com/prometheus-operator/kube-prometheus/main/manifests/alertmanager-secret.yaml)).
Paging services such as PagerDuty, whose history `oncall-primer` tells, do the last step: reaching the person.

**Where this lab fits.** It is the first hands-on lab of the module "On-call: who gets the page", and the first
of the `oncall-shift` series. Here you route Copperleaf's alerts by severity and by rotation.
`oncall-shift-escalate` keeps these routes and adds what happens when nobody answers, and `oncall-shift-fatigue`
plays a whole shift through them and counts the pages.

## Before you start

- `oncall-primer`: what on-call is for, primary and secondary, and page, ticket or log only.
- `oncall-reading-fatigue`: time intervals, `continue`, and checking a routing tree with `amtool`.
- `auto-observability-alerts`: alert rules, `for:`, and how Alertmanager groups alerts and sends them to a
  receiver. Alert design belongs there; this lab is about the people the alerts reach.

You should also know, in outline, what Open Shortest Path First (OSPF) and the Border Gateway Protocol (BGP) do.
The shop's network runs both, but you change neither here.

## Scenario

Copperleaf Outfitters sells outdoor gear from two web servers, `web1` and `web2`, behind two Internet edges.
Prometheus on `mon` watches the shop the way a customer sees it (a Hypertext Transfer Protocol (HTTP) probe on `cust1` and `cust2`) and
watches the network and the servers from the inside. Its rules are the Observability team's and are fine.

What is not fine is the next step. Alertmanager sends **every** alert, whatever its severity, to the pager, and
the pager pages **you**, day and night. A core link that flaps while OSPF routes around it wakes you up exactly
like the shop going down.

lee, the operations manager, has put you and jo on a rotation. In this lab you route the shop's alerts to
people: critical alerts page whoever holds the pager, warnings open a ticket in Gitea for working hours, and
information is only logged. You prove each route with a test file, then fire a test warning and a test
critical alert and follow each one to where it lands.

> **The lab compresses time.** A lab **day** is 20 minutes, counted from the moment the lab's clock starts it
> (`oncall-clock reset`), in Coordinated Universal Time (UTC). It has four **shifts** of 5 minutes: you, jo, you, jo. Its second half, minutes
> 10 to 20, is the lab's **night**, its quiet hours.
>
> A real rotation hands the pager over far less often: the
> Google Site Reliability Engineering (SRE) book's numbers assume week-long shifts, with each engineer on call one week every month. The
> lab's values are picked so that a whole day fits in one sitting; they are not advice.

| Node | Role | Address |
|---|---|---|
| `mon` | your terminal. Prometheus `:9090`, Alertmanager `:9093`, pyite-pager `:9095`, ntfy `:2586`, oncall-ticket `:9097` | `eth1` `192.168.0.12/24` |
| `git` | Gitea `:3000`, the team's tracker `netops/ops` (labels `alert`, `handover`, `incident`) | `eth1` `192.168.0.11/24` |
| `edge1`, `edge2` | FRRouting (FRR) edges: external BGP to `isp1` and `isp2`, OSPF inside | lo `10.255.0.1`, `.2`; `eth1` `192.168.0.1`, `.2` |
| `core1`, `core2` | FRR cores, OSPF area 0; the shop's two server networks; `core1 eth3`–`core2 eth3` is the core link | lo `10.255.0.3`, `.4`; `eth1` `192.168.0.3`, `.4` |
| `isp1`, `isp2` | the two Internet service providers (ISPs), each with a customer network | lo `10.255.1.1`, `.2` |
| `web1`, `web2` | the shop (nginx), with oncall-node `:9310` for disk and nginx state | `eth2` `198.51.100.10`, `198.51.100.74` |
| `cust1`, `cust2` | customers: ops-probe `:9115` asks `web1`, `web2` and "the shop" (either one) every second | `eth2` `203.0.113.10`, `192.0.2.10` |
| `sw1` | the ops local area network (LAN) `192.168.0.0/24`, management only, never routed | — |

The people: **you** and **jo** share the pager, **lee** is the last name on the escalation list (next lab),
**sam** is the network engineer and **priya** owns the shop as a service. Each has a Gitea account with a
test password for this lab only: `<name>-lab-pw1`.

> **What's real here.** Prometheus, Alertmanager 0.27, `amtool`, ntfy and Gitea are the real programs.
> `pyite-pager` is PYITE's small stand-in for a paging service (PagerDuty, Opsgenie): it turns a
> notification into a page, sends it to a person's ntfy topic (a named channel on the ntfy push-message server) and keeps a log. `oncall-ticket` is a
> small receiver that opens Gitea issues. `oncall-clock`, `oncall-alerts` and `oncall-routes-test` are
> the lab's helpers, and each one says below exactly what it does.

## Concepts for this lab

### Page, ticket or log

A page interrupts a person, wherever they are, whatever they are doing, at any hour. That is a heavy thing to
do to someone, so the Google SRE book sets a rule for it: every page should be actionable, and should need a
human now. Anything that needs a person but can wait for the morning is a **ticket**: it sits in the team's
tracker until working hours. Anything nobody has to act on is **logged**: it is there when someone looks
back, and it interrupts nobody.

Copperleaf's rules already carry the answer in a label. Each alert has a `severity`, which says how urgent it
is, and a `service`, which says what it belongs to:

| Alert | What happened | `severity` | Who should hear |
|---|---|---|---|
| `ShopDownFromCustomer` | neither web server answers a customer: the shop is down for them | `critical` | a person, now: page |
| `WebDown` | one web server doesn't answer a customer; the other may still carry the shop | `critical` | a person, now: page |
| `DiskFilling` | `web1`'s log filesystem is over 85 % full | `warning` | someone this week: ticket |
| `BGPPeerDown` | one ISP session is down; the other ISP still carries the shop | `warning` | someone in working hours: ticket |
| `LinkDown` | a core link is down; OSPF routes around it | `info` | nobody: log |

A severity is a promise about what an alert needs, and routing keeps it. Whether `WebDown` should really
be critical is a question you come back to in `oncall-shift-fatigue`.

### Alertmanager's routing tree

Alertmanager decides who hears about an alert, and how, with a **routing tree**. The top of the tree, the
`route:` block, catches every alert: it may not have matchers. Under it, `routes:` lists child routes, each
with `matchers` (label tests like `severity="critical"`) and a `receiver`. An alert walks the children in the
order they are written. With `continue` left at its default, `false`, it stops at the **first** child that
matches. If no child matches, the alert stays at the top route and goes to the top route's receiver.

`continue: true` on a child says: send to this route, then keep trying the next siblings. You need it here
because two routes match every critical alert, one for you and one for jo, and only the one whose shift is on
should send. A **receiver** is a named list of ways to notify: email, chat, a webhook. Here all four are
webhooks, plain HTTP POSTs of a JavaScript Object Notation (JSON) message:

| Receiver | Uniform Resource Locator (URL) | What happens there |
|---|---|---|
| `pager-you` | `http://127.0.0.1:9095/alertmanager?to=you` | pyite-pager pages you on the ntfy topic `page-you` |
| `pager-jo` | `http://127.0.0.1:9095/alertmanager?to=jo` | pyite-pager pages jo on `page-jo` |
| `ticket` | `http://127.0.0.1:9097/ticket` | oncall-ticket opens an issue in `netops/ops`, label `alert` |
| `log` | `http://127.0.0.1:9097/log` | oncall-ticket writes one JSON line to `/var/log/oncall-alerts.jsonl` |

`?to=you` tells the pager who the primary is, so the pager's own rotation is skipped: Alertmanager decides
the rotation, through its time intervals.

### Time intervals: the rotation in Alertmanager

A **time interval** is a named set of times under `time_intervals:` (times of day, weekdays, dates). A route
with `active_time_intervals: [you-shift]` sends only while `you-shift` holds; outside it, the route "otherwise
acts normally", in the words of Alertmanager's documentation. That means it still catches the alert and ends
the search unless `continue` is set. It just sends nothing.

Three more rules from the same page matter:
times include the start and exclude the end, a range can't cross midnight, and without a `location` the
times are UTC. Active intervals are not inherited by child routes, and the top route can't have any.

Active intervals need Alertmanager 0.24.0 or later, so an older guide or example won't use them (`oncall-reading-fatigue` lists
the releases).

So the two critical routes look like this, with `continue: true` on the first:

```yaml
    - matchers: ['severity="critical"']
      receiver: pager-you
      active_time_intervals: [you-shift]
      continue: true
    - matchers: ['severity="critical"']
      receiver: pager-jo
      active_time_intervals: [jo-shift]
```

In your shift the first route sends and the second, inactive, sends nothing. In jo's shift the first is
inactive, `continue` carries the alert on, and the second sends. Without `continue: true` the first route
would catch every critical alert in jo's shift too, send nothing, and end the search: nobody would be paged.

### Why the lab writes its own intervals

A real rotation is one line per shift: `09:00` to `17:00` on weekdays, in `location: Europe/Berlin`. The lab's
day is 20 minutes long and starts whenever you start it, so its intervals are dozens of 5-minute ranges that
change with every start. Nobody should type those. `oncall-clock reset` writes them: it starts a lab day at
the next full minute (UTC), computes four intervals for the 24 hours after it, and writes them between the two
marker lines in Alertmanager's file and in your copy:

```yaml
# oncall-clock: begin
# oncall-clock: end
```

| Interval | Holds while |
|---|---|
| `you-shift` | minutes 0–5 and 10–15 of every lab day |
| `jo-shift` | minutes 5–10 and 15–20 |
| `quiet-hours` | minutes 10–20: the lab's night |
| `office-hours` | minutes 0–10: the lab's working day |

It also writes `/var/lib/oncall/clock.json`, which the checks and the next labs read, and `oncall-clock show`
says who is on call now. Your routes only **name** the intervals; leave the two marker lines in your file.

### Your copy, and putting it in use

The files in use are `/etc/alertmanager/alertmanager.yml`, `/etc/prometheus/rules/copperleaf.yml` and
`/etc/pyite-pager/pager.yaml`. You edit your copies in `/root/oncall` and put them in use with
`oncall-alerts use yours`; `oncall-alerts use found` goes back to the team's. Before it changes anything it
copies your three files to a scratch directory, puts the clock's current block between your markers, and
runs `amtool check-config`, `promtool check rules` and `pyite-pager check`. If one fails, it prints why and
changes nothing. Only then does it copy them into place, reload Alertmanager and Prometheus, and restart the
pager: a configuration is checked before it can page anybody.

### Testing a routing tree

`amtool config routes --config.file=FILE` prints the tree. `amtool config routes test --config.file=FILE`
takes an alert's labels as `name=value` arguments and prints the receivers the alert reaches, comma-separated.
With `--verify.receivers=pager-you,pager-jo` it also exits with code 1 if those are not the receivers, which
makes a routing decision something a script can test. `amtool` reads the tree, not the clock: it reports
every route that matches, whatever time it is.

`oncall-routes-test FILE` runs a whole file of such tests. Each line is the receivers you expect, then the
alert's labels; `#` starts a comment:

```text
# receivers (in order)   the alert's labels
ticket                   alertname=DiskFilling severity=warning service=shop node=web1
```

## Part 1 — Route each severity to its receiver

As found, the whole tree is one route. Everything goes to the one receiver, `pager`, whose webhook has no
`?to=`, and the pager's own rotation has you on call all day:

```bash on:mon
oncall-clock show
oncall-alerts which
amtool config routes --config.file=/etc/alertmanager/alertmanager.yml
```

```text
now 07:54:37 UTC: jo on call, night (quiet hours); next shift at 07:55
found

Warning: --config.file flag overrides the --alertmanager.url.
Routing tree:
.
└── default-route  receiver: pager
```

The first line comes from the lab's clock, the last from Alertmanager's file. The `Warning:` line is
`amtool` saying that `--config.file` wins over the address in its settings file; it is harmless, and every
`amtool config` command on mon prints it.

```show
title: "Who should hear about each alert"
text: "The shop's five alerts, as Copperleaf's rules label them, and where your routes send each one."
simplifies: "The rules' expressions, for: and annotations are left out; WebDown and ShopDownFromCustomer each fire once per customer."
scene:
  type: table
  from: "oncall-shift configs: rules.yml (Observability) and the route lab's solution"
tables:
  alerts:
    columns: [alert, severity, as found, yours]
    rows:
      - [ShopDownFromCustomer, critical, "pager: you, all day", ""]
      - [WebDown, critical, "pager: you, all day", ""]
      - [DiskFilling, warning, "pager: you, all day", ""]
      - [BGPPeerDown, warning, "pager: you, all day", ""]
      - [LinkDown, info, "pager: you, all day", ""]
simulate:
  - caption: "As found, there is one route and one receiver. Every alert, whatever its severity, pages you, day and night: a flapping core link that OSPF routes around wakes you exactly like the shop going down."
    mark: {alerts: {LinkDown: bad, BGPPeerDown: bad, DiskFilling: bad}}
  - caption: "Critical alerts mean customers are hurt now. They page whoever holds the pager: pager-you in your shift, pager-jo in jo's."
    tables: {alerts: {set: [[ShopDownFromCustomer, critical, "pager: you, all day", "page: pager-you or pager-jo"], [WebDown, critical, "pager: you, all day", "page: pager-you or pager-jo"]]}}
    mark: {alerts: {ShopDownFromCustomer: ok, WebDown: ok, LinkDown: null, BGPPeerDown: null, DiskFilling: null}}
  - caption: "Warnings need a person, but in working hours: a disk filling over days, one ISP session down while the other carries the shop. They open a ticket in netops/ops."
    tables: {alerts: {set: [[DiskFilling, warning, "pager: you, all day", "ticket in netops/ops"], [BGPPeerDown, warning, "pager: you, all day", "ticket in netops/ops"]]}}
    mark: {alerts: {DiskFilling: info, BGPPeerDown: info}}
  - caption: "Info needs nobody: OSPF has already routed around the link. It is logged, and anything no route takes falls to the top route's receiver, log, never to a page."
    tables: {alerts: {set: [[LinkDown, info, "pager: you, all day", "log only"]]}}
    mark: {alerts: {LinkDown: muted}}
```

**Predict:** in your routes the first critical route has `continue: true` and is active only in `you-shift`.
In jo's shift, which receivers will `amtool config routes test` report for a critical alert, and which one
will actually send?

**Task 1.** Write your routes into your copy, `/root/oncall/alertmanager.yml`, and put it in use. The whole
file goes in at once, so the block is safe to paste again.

```bash on:mon
cat > /root/oncall/alertmanager.yml <<'YML'
# Copperleaf's routing, by severity: critical pages the person on call, warnings open a ticket, info is logged.
route:
  receiver: log                 # anything no route below takes: logged, never a page
  group_by: ['...']
  group_wait: 5s
  group_interval: 30s
  repeat_interval: 2m
  routes:
    - matchers: ['severity="critical"']
      receiver: pager-you
      active_time_intervals: [you-shift]
      continue: true            # and go on to the next route: jo's, which is active in jo's shift
    - matchers: ['severity="critical"']
      receiver: pager-jo
      active_time_intervals: [jo-shift]
    - matchers: ['severity="warning"']
      receiver: ticket
    - matchers: ['severity="info"']
      receiver: log
receivers:
  - name: pager-you
    webhook_configs: [{url: "http://127.0.0.1:9095/alertmanager?to=you", send_resolved: true}]
  - name: pager-jo
    webhook_configs: [{url: "http://127.0.0.1:9095/alertmanager?to=jo", send_resolved: true}]
  - name: ticket
    webhook_configs: [{url: "http://127.0.0.1:9097/ticket", send_resolved: true}]
  - name: log
    webhook_configs: [{url: "http://127.0.0.1:9097/log", send_resolved: true}]
# oncall-clock: begin
# oncall-clock: end
YML
oncall-alerts use yours
```

<details class="deeper"><summary>Going deeper: what each part of the file does</summary>

- `receiver: log` on the top route is the fallback. An alert with no `severity`, or a severity nobody
  expected, is logged rather than paged.
- `group_by: ['...']` and the three timers are the team's, unchanged: `'...'` groups by every label, so each
  alert is its own message. `oncall-shift-fatigue` measures what that costs and changes it.
- `matchers: ['severity="critical"']` is a list of label tests, all of which must hold. The quotes inside
  the quotes are the matcher syntax: label, operator `=`, value.
- `send_resolved: true` sends a second message when the alert stops, so a ticket gets a "resolved" comment
  and a page is marked resolved.
- The two marker lines stay empty in your file. `oncall-alerts` puts the clock's block between them in the
  scratch copy it checks, and `oncall-clock reset` rewrites it in both files.

</details>

```text
in use: yours (Alertmanager and Prometheus reloaded, the pager restarted)
```

Look at what the clock wrote into the file in use, and read the tree:

```bash on:mon
grep -A5 'name: you-shift' /etc/alertmanager/alertmanager.yml
grep -c start_time /etc/alertmanager/alertmanager.yml
amtool config routes --config.file=/etc/alertmanager/alertmanager.yml
```

```text
  - name: you-shift
    time_intervals:
      - times:
          - {start_time: '07:55', end_time: '08:00'}
          - {start_time: '08:05', end_time: '08:10'}
433
Warning: --config.file flag overrides the --alertmanager.url.
Routing tree:
.
└── default-route  receiver: log
    ├── {severity="critical"}  continue: true  receiver: pager-you
    ├── {severity="critical"}  receiver: pager-jo
    ├── {severity="warning"}  receiver: ticket
    └── {severity="info"}  receiver: log
```

433 time ranges for one day of the lab: that is why the clock writes them. `oncall-clock reset` had started
this lab day at 07:55:00 UTC, so `you-shift` holds from 07:55 to 08:00, then from 08:05 to 08:10, and
`jo-shift` fills the gaps.

```show
title: "One lab day, as oncall-clock wrote it"
text: "The four intervals of a lab day that started at 07:55 UTC, read from the file in use."
simplifies: "The first 20 minutes of the 24 hours the clock writes; office-hours is the day half, left out."
scene:
  type: lanes
  from: "oncall-clock reset at 07:54:37 UTC and the file in use, a throwaway run of mon's tools (Dec 24)"
  lanes: [{you: you-shift}, {jo: jo-shift}, {night: quiet-hours}]
  slots: [{a: "07:55–08:00"}, {b: "08:00–08:05"}, {c: "08:05–08:10"}, {d: "08:10–08:15"}]
simulate:
  - caption: "oncall-clock reset printed: lab day starts 07:55:00 UTC, you until 08:00, then jo, night from 08:05. The first five minutes are your shift."
    pins: {now: a}
    mark: {you.a: {text: "on call", tone: ok}}
  - caption: "At 08:00 jo-shift holds and you-shift doesn't. Your route catches a critical alert, sends nothing, and continue: true carries it to jo's route."
    pins: {now: b}
    mark: {jo.b: {text: "on call", tone: ok}}
  - caption: "At 08:05 the pager is yours again, and the lab's night begins: quiet-hours holds until 08:15. Only what can't wait until morning should reach you now."
    pins: {now: c}
    mark: {you.c: {text: "on call", tone: ok}, night.c: {text: night, tone: warn}}
  - caption: "08:10 to 08:15 is jo's night shift. At 08:15 a new lab day starts and the pattern repeats, 72 times in 24 hours."
    pins: {now: d}
    mark: {jo.d: {text: "on call", tone: ok}, night.d: {text: night, tone: warn}}
```

### What happened

`oncall-alerts` checked your file with the clock's block in it, put it in use and reloaded Alertmanager.
The tree now has four children under the default route, `continue: true` on the first. The printout
leaves out the time intervals, and the grouping and timing every child inherits from the top route.

The answer to the prediction: `amtool` reports `pager-you,pager-jo` at any time, because both routes match.
In jo's shift only `pager-jo` sends. A route outside its active interval still catches the alert, and
without `continue` the search would end there, silently.

```quiz
question: "In jo's shift a critical alert arrives. Your first critical route is active only in you-shift and has continue: true. What happens?"
choices:
  - text: "Your route catches it and sends nothing; continue carries it on to jo's route, which is active and sends"
    correct: true
    why: "An inactive route otherwise acts normally: it matches, sends nothing, and continue decides whether the search goes on."
  - text: "Your route doesn't match, because it is inactive"
    why: "Matching is about labels. The time interval only decides whether a matched route sends."
  - text: "Both of you are paged, because continue: true sends to both"
    why: "continue makes Alertmanager try the next route; the inactive route still sends nothing."
```

```quiz
question: "An alert arrives with no severity label at all. Where does it go with your routes?"
choices:
  - text: "To log: no child matches, so it stays at the top route, whose receiver is log"
    correct: true
    why: "The top route catches everything; its receiver handles what no child takes."
  - text: "Nowhere: Alertmanager drops alerts that match no route"
    why: "Every alert matches the top route, which has no matchers."
  - text: "To pager-you, the first route"
    why: "The first route matches only severity=critical."
```

## Part 2 — Prove the routes with a test file

A routing tree is code: it decides who is woken up, and a one-character mistake (`severity="Critical"`)
can send the shop's outage to a log file nobody reads. Code gets tests: a **routing test file** says, one
line per kind of alert, which receivers it must reach, and runs before every change goes in.

`amtool config routes test` does one line's work. With `--verify.receivers` it compares and sets its exit
code, so a script can count passes and failures:

```bash on:mon
amtool config routes test --config.file=/etc/alertmanager/alertmanager.yml --tree \
  alertname=ShopDownFromCustomer severity=critical service=shop customer=cust1
amtool config routes test --config.file=/etc/alertmanager/alertmanager.yml \
  --verify.receivers=pager-you alertname=WebDown severity=critical service=shop; echo "exit $?"
```

```text
Warning: --config.file flag overrides the --alertmanager.url.
Matching routes:
.
└── default-route
    ├── {severity="critical"}  receiver: pager-you
    └── {severity="critical"}  receiver: pager-jo


pager-you,pager-jo
Warning: --config.file flag overrides the --alertmanager.url.
pager-you,pager-jo
WARNING: Expected receivers did not match resolved receivers.
exit 1
```

- `--tree` draws only the routes the alert took: down from the default route, into both critical routes.
- The labels after the flags are the alert. Give the ones your matchers look at, and a few real ones
  (`alertname`, `service`), so the test reads like the alert it stands for.
- `--verify.receivers=pager-you` expected only you. The alert reached `pager-you,pager-jo`, so `amtool`
  printed the warning and exited 1. The order matters: it is the order the routes are written in.

```show
title: "The same test file, two configurations"
text: "oncall-routes-test runs every line through amtool --verify.receivers. Left: the team's configuration. Right: yours."
simplifies: "Long lines cut after their first labels (…)."
scene:
  - type: terminal
    id: found
    host: "mon: the team's configuration"
    prompt: "#"
    from: "oncall-shift-route on mon, solved, test dispatcher capture, Dec 25 2026"
  - type: terminal
    id: yours
    host: "mon: yours, in use"
    prompt: "#"
    from: "oncall-shift-route on mon, yours in use, the same capture, Dec 25 2026"
simulate:
  - caption: "Against the team's file every line fails: every alert goes to the one receiver, pager."
    run:
      found:
        cmd: oncall-routes-test /root/oncall/routes-test.txt /etc/oncall/files/alertmanager-found.yml
        out: |
          FAIL  want pager-you,pager-jo, got pager  <=  alertname=ShopDownFromCustomer severity=critical …
          FAIL  want pager-you,pager-jo, got pager  <=  alertname=WebDown severity=critical service=shop …
          FAIL  want ticket, got pager  <=  alertname=DiskFilling severity=warning service=shop node=web1
          FAIL  want ticket, got pager  <=  alertname=BGPPeerDown severity=warning service=network node=edge2
          FAIL  want log, got pager  <=  alertname=LinkDown severity=info service=network node=core1
          FAIL  want log, got pager  <=  alertname=Unknown
          0 passed, 6 failed
        hl: {"0 passed, 6 failed": bad}
  - caption: "Against yours every line passes: critical to both pager routes in order, warnings to ticket, info and the unknown alert to log."
    run:
      yours:
        cmd: oncall-routes-test /root/oncall/routes-test.txt
        out: |
          PASS  pager-you,pager-jo  <=  alertname=ShopDownFromCustomer severity=critical service=shop …
          PASS  pager-you,pager-jo  <=  alertname=WebDown severity=critical service=shop target=web1
          PASS  ticket  <=  alertname=DiskFilling severity=warning service=shop node=web1
          PASS  ticket  <=  alertname=BGPPeerDown severity=warning service=network node=edge2
          PASS  log  <=  alertname=LinkDown severity=info service=network node=core1
          PASS  log  <=  alertname=Unknown
          6 passed, 0 failed
        hl: {"6 passed, 0 failed": ok}
  - caption: "The last line is the fallback: an alert with no severity at all must be logged, never paged. A test for what should not happen is as useful as one for what should."
    run:
      yours:
        hl: {"PASS  log  <=  alertname=Unknown": info}
```

**Predict:** which line of the file below would catch someone changing the top route's receiver from `log`
to `pager-you`?

**Task 2.** Write the routing test file and run it against the configuration in use.

```bash on:mon
cat > /root/oncall/routes-test.txt <<'TXT'
# receivers (in order)   the alert's labels
pager-you,pager-jo       alertname=ShopDownFromCustomer severity=critical service=shop customer=cust1
pager-you,pager-jo       alertname=WebDown severity=critical service=shop target=web1
ticket                   alertname=DiskFilling severity=warning service=shop node=web1
ticket                   alertname=BGPPeerDown severity=warning service=network node=edge2
log                      alertname=LinkDown severity=info service=network node=core1
log                      alertname=Unknown
TXT
oncall-routes-test /root/oncall/routes-test.txt
```

```text
PASS  pager-you,pager-jo  <=  alertname=ShopDownFromCustomer severity=critical service=shop customer=cust1
PASS  pager-you,pager-jo  <=  alertname=WebDown severity=critical service=shop target=web1
PASS  ticket  <=  alertname=DiskFilling severity=warning service=shop node=web1
PASS  ticket  <=  alertname=BGPPeerDown severity=warning service=network node=edge2
PASS  log  <=  alertname=LinkDown severity=info service=network node=core1
PASS  log  <=  alertname=Unknown
6 passed, 0 failed
```

`oncall-routes-test FILE [CONFIG]` tests the configuration in use unless you name another file. Name your
working copy to test a change before you put it in use. Your copy has empty markers, though, and
`amtool check-config /root/oncall/alertmanager.yml` on its own says why that matters:

```text
Checking '/root/oncall/alertmanager.yml'  FAILED: undefined time interval "you-shift" used in route
```

Your routes name intervals that only exist once the clock's block is in. That is why `oncall-alerts` checks
a scratch copy with the block, and why the tests run against the file in use.

### What happened

Each line went through `amtool config routes test --verify.receivers`, and all six matched. Against the
team's file the same six fail, which is the point of a test: it fails before the fix and passes after. The
line that answers the prediction is the last one. `alertname=Unknown` has no severity, so only the top route
takes it: if someone made the top receiver `pager-you`, that line would fail, and a mislabeled alert could
page someone at night.

A routing test proves the tree, not the clock. Both critical lines expect `pager-you,pager-jo`, whatever the
time; which of the two sends is decided by the intervals when the alert arrives. Part 3 tests that half.

```quiz
question: "Why does every critical line in the test file expect pager-you,pager-jo, even though only one of you is paged?"
choices:
  - text: "amtool reports every route that matches the labels; the time intervals decide at send time which one sends"
    correct: true
    why: "A routing test reads the tree without the clock. The clock half is tested by sending a real alert."
  - text: "Because both of you are always paged for critical alerts"
    why: "Only the route whose shift is on sends; the other is inactive."
  - text: "Because the test file is wrong and should list one receiver"
    why: "With one receiver listed, --verify.receivers would fail: amtool resolves both."
```

```quiz
question: "amtool check-config fails on /root/oncall/alertmanager.yml with 'undefined time interval you-shift'. What does that mean?"
choices:
  - text: "Your copy's markers are empty; the intervals exist once the clock's block is put between them, which oncall-alerts does before it checks"
    correct: true
    why: "Your routes name intervals the clock writes; the check of the copy in use passes."
  - text: "The routes are wrong and must define you-shift themselves"
    why: "The lab's clock writes the intervals; hand-written 5-minute ranges would be wrong by the next reset."
  - text: "Alertmanager doesn't support time intervals in 0.27"
    why: "time_intervals and active_time_intervals are documented and used in the file in use."
```

## Part 3 — Fire a test alert and follow it

The tests proved the tree. Now prove the whole path, the way an alert really travels: into Alertmanager,
through a route at the time it arrives, out to a receiver, and on to where a person sees it. `amtool alert
add` posts an alert to Alertmanager's application programming interface (API) exactly as Prometheus would, so nothing on the routers has to
break.

```bash on:mon
oncall-clock show
```

```text
now 23:41:14 UTC: jo on call, working day; next shift at 23:45
```

(A later run, Dec 25: jo was on call.)

**Predict:** you send a warning and a critical alert together. Which one reaches a phone, and which one
reaches Gitea? About how long after you send them, with `group_wait: 5s`?

**Task 3.** Send a test warning and a test critical alert, each ending by itself in 90 seconds.

```bash on:mon
end=$(date -u -d @$(( $(date +%s) + 90 )) +%Y-%m-%dT%H:%M:%SZ)
amtool alert add alertname=RouteTestWarning severity=warning service=shop --end="$end" --annotation='summary="route test: a warning"'
amtool alert add alertname=RouteTestCritical severity=critical service=shop --end="$end" --annotation='summary="route test: a critical alert"'
amtool alert query
```

- `alertname=… severity=… service=…` are the alert's labels. Routing reads them; the severity decides the
  route.
- `--end` is when the alert stops by itself, in the Request for Comments (RFC) 3339 form (`2026-12-25T23:43:18Z`). Prometheus keeps
  re-sending a real alert while it fires; a test alert that is sent once needs an end, or it stays until
  Alertmanager's resolve timeout. `date -d @N` turns "now plus 90 seconds" into that form.
- `--annotation='summary="…"'` adds the summary line the pager and the ticket show. The value is quoted the
  way `amtool`'s matcher parser expects.

```text
Alertname          Starts At                Summary                       State
RouteTestWarning   2026-12-25 23:43:18 UTC  route test: a warning         active
RouteTestCritical  2026-12-25 23:43:18 UTC  route test: a critical alert  active
```

<details class="deeper"><summary>Going deeper: why Starts At shows the end time</summary>

The **Starts At** is the end time, not now: the command gave no `--start`, and Alertmanager's API sets a
missing start to the alert's end when it has one. It changes nothing about routing; add
`--start=$(date -u +%Y-%m-%dT%H:%M:%SZ)` if you want the column to read true.

</details>

```show
title: "Two test alerts, two destinations"
text: "One run: the warning goes to the ticket receiver, the critical alert to the person on call, jo at that moment."
simplifies: "The times are rounded to the second where the logs are."
scene:
  type: ladder
  from: "oncall-shift-route Task 3, the logs on mon, whole-lab dispatcher run (Dec 25)"
  parties: [{amtool: "mon: amtool"}, {am: Alertmanager}, {ticket: oncall-ticket}, {gitea: "Gitea netops/ops"}, {pager: pyite-pager}, {ntfy: "ntfy page-jo"}]
simulate:
  - caption: "23:41:49. amtool posts both alerts to Alertmanager's API, as Prometheus would."
    send:
      - {from: amtool, to: am, label: "RouteTestWarning, warning", time: "23:41:48.8"}
      - {from: amtool, to: am, label: "RouteTestCritical, critical", time: "23:41:49.2"}
  - caption: "23:41:53, about group_wait (5 s) later. The warning took the third route: Alertmanager posts it to the ticket receiver."
    send:
      - {from: am, to: ticket, label: "POST /ticket (receiver ticket)", time: "23:41:53"}
  - caption: "oncall-ticket opens an issue in netops/ops, labeled alert, as the alertmanager account. Gitea answered with #2: #1 is jo's handover from last week."
    send:
      - {from: ticket, to: gitea, label: "POST /repos/netops/ops/issues"}
  - caption: "23:41:54. The critical alert matched both critical routes. The clock had jo on call, inside jo-shift: pager-jo sends, pager-you is inactive and sends nothing."
    send:
      - {from: am, to: pager, label: "POST /alertmanager?to=jo", time: "23:41:54.2"}
    mark: {pager: "P0001, primary jo"}
  - caption: "23:41:54.811. The pager publishes page P0001 to jo's topic, page-jo, with priority 5 and an Acknowledge button."
    send:
      - {from: pager, to: ntfy, label: "[P0001] critical: RouteTestCritical", time: "23:41:54.811"}
```

Follow the critical alert into the pager, and the warning into the ticket receiver's log:

```bash on:mon
pyite-pager pages
grep P0001 /var/log/pyite-pager.jsonl
tail -2 /var/log/oncall-ticket.jsonl
oncall-check paged
```

```text
PAGE   CREATED (UTC)        SEV       ALERT                        TO             ACKED BY  MARK      STATE
P0001  2026-12-25 23:41:54  critical  RouteTestCritical            jo             -         -         OPEN
{"ts": "2026-12-25T23:41:54.212Z", "event": "page", "page": "P0001", "alerts": [{"alertname": "RouteTestCritical", … "receiver": "pager-jo", "source": null, "primary": "jo", "dup_of": null, "after_hours": null}
{"ts": "2026-12-25T23:41:54.811Z", "event": "send", "page": "P0001", "to": "jo", "step": 0, "topic": "page-jo", "ok": true, "error": null, "kind": "page"}
{"ts": "2026-12-25T23:41:53Z", "path": "/ticket", "receiver": "ticket", "status": "firing", "alerts": ["RouteTestWarning"]}
correct: P0001 paged jo, on call at 23:41:54
```

`oncall-check ticket` names the warning's issue:

```text
correct: #2 [alert] RouteTestWarning: route test: a warning
```

The pager's log has two events for the page: `page`, the notification from Alertmanager's `pager-jo`
receiver with jo as primary, and `send`, the message to jo's topic at step 0 (the primary; the next lab adds
steps). The ticket receiver logged the warning's notification from the `ticket` receiver.

**On your phone, or in the browser.** [Open ntfy](web:mon:2586) and subscribe to the topics `page-you` and
`page-jo`: the page is on the on-call person's topic. It reads `[P0001] critical: RouteTestCritical`, with the summary and an
**Acknowledge** button. [Open Gitea](web:git:3000), sign in as `you`
(password `you-lab-pw1`), open `netops/ops` and filter the issues by the label `alert`: the warning is an
issue titled `[alert] RouteTestWarning: route test: a warning`, opened by `alertmanager`.

About 90 seconds after you sent them, both alerts end. Alertmanager sends each receiver a resolved message:
the ticket gets a "Resolved at …" comment and stays open: a person closes a ticket when the cause is
fixed. The page is marked resolved.

### What happened

Both alerts entered the same tree. The warning matched the third child only: `ticket`. The critical alert
matched both critical routes; at 23:41 in that run `jo-shift` held, so `pager-jo` sent, and `pager-you`,
outside `you-shift`, sent nothing. After about five seconds of `group_wait`, the page reached jo's topic.

That is the routing half of on-call. It says nothing yet about what happens if you don't answer: `P0001` is
`OPEN`, and as the pager is configured it will stay with the one person it paged, unanswered, forever. That is the next lab.

```quiz
question: "You send a critical test alert at 08:02 in this lab day (jo's shift, 08:00–08:05). Where does it land?"
choices:
  - text: "On page-jo: your route is inactive, continue carries the alert to jo's route, which is active"
    correct: true
    why: "The tree is the same; the time intervals at the moment it arrives pick the receiver."
  - text: "On page-you, because your route is written first"
    why: "Written first means tried first; an inactive route sends nothing."
  - text: "In Gitea, because nobody's route is active"
    why: "jo-shift holds at 08:02, and critical alerts never go to the ticket route."
```

```quiz
question: "Why does the test alert need --end?"
choices:
  - text: "amtool sends it once; without an end it stays active until Alertmanager's resolve timeout, as if it were still firing"
    correct: true
    why: "Prometheus re-sends a firing alert; a one-shot alert needs to say when it stops."
  - text: "Alertmanager rejects alerts without an end"
    why: "It accepts them; they just stay until the resolve timeout."
  - text: "--end sets when the page escalates"
    why: "Escalation is the pager's, in pager.yaml (next lab)."
```

## Implementation notes

<details class="deeper"><summary>Three things observed in this lab's runs</summary>

- `amtool config` commands print `Warning: --config.file flag overrides the --alertmanager.url.` on mon,
  because `/root/.config/amtool/config.yml` sets an Alertmanager address for `amtool alert`. The warning is
  on standard error; `oncall-routes-test` captures it into its FAIL lines.
- `amtool alert add` without `--start`: Alertmanager 0.27's API sets a missing start to the alert's end
  (`api/v2/api.go`, "Ensure StartsAt is set"), so **Starts At** shows the end time.
- With rotation by `active_time_intervals`, a resolved message for a page sent in one shift is sent through
  the same route, which is inactive after the shift change. The pager's own documentation flags this as
  untested: such a page may stay open in the pager after the alert ended.

</details>

## Security lens

- A routing tree decides who is woken up, which makes it a target. Changing the top receiver to `log`, or one
  matcher to `severity="Critical"`, silences the shop's outage without a single alert being deleted. The
  routing test file and `oncall-alerts`' checks are how a change like that becomes visible; keep the file in
  version control and run it in review.
- Alertmanager's API on `:9093` and the pager's on `:9095` take requests without a login in this lab:
  anyone on the ops LAN can post a fake critical alert and page you, or silence a real one. In production put
  both behind authentication on a management network, and alert on silences being created.
- Webhook messages carry every label and annotation into Gitea issues: keep secrets and customer data out of
  them.

## Summary

- You routed the shop's alerts by severity: critical alerts page whoever is on shift, warnings open a ticket in
  Gitea, and information is only logged.
- Alertmanager tries the child routes in the order they are written and stops at the first match, unless that
  route says to continue. What no child takes goes to the top route's receiver, here the log.
- A time interval decides whether a route sends, not whether it matches. A route outside its interval still
  catches the alert, so the first person's route needs continue, or nobody is paged in the second person's
  shift.
- The lab's clock writes the rotation's intervals, and your routes only name them.
- Your routing test file failed on the team's configuration and passed on yours. It also has a case for an alert
  nobody expected.
- A routing test proves the tree and not the clock. A test alert proves the rest: you followed a warning to a
  Gitea issue and a critical alert to the phone of the person on call.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Severity | the label that says how urgent an alert is; routing uses it to choose who hears | Page, ticket or log |
| Ticket | work that needs a person but can wait for working hours, kept in the team's tracker | Page, ticket or log |
| Routing tree | the top route and its child routes, which decide who hears about an alert | Alertmanager's routing tree |
| Matcher | a label test on a route, which an alert must pass to take that route | Alertmanager's routing tree |
| Continue | a setting on a child route: send here, then keep trying the next siblings | Alertmanager's routing tree |
| Receiver | a named list of ways to notify, such as email, chat or a webhook | Alertmanager's routing tree |
| Webhook | a notification sent as a plain HTTP POST of a JSON message | Alertmanager's routing tree |
| Active time interval | a named set of times outside which a route sends nothing | Time intervals: the rotation in Alertmanager |
| Routing test file | a file with one line per kind of alert, saying which receivers it must reach | Part 2 — Prove the routes with a test file |
| Resolved message | the second message a receiver gets when the alert ends | Part 3 — Fire a test alert and follow it |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check oncall-shift-route
```

## Further consideration

1. `WebDown` is critical, but with one web server down the other still carries the shop. Should it page at
   night, open a ticket, or page only in working hours (`active_time_intervals: [office-hours]` on a route of
   its own)? What would you need to know about the shop to decide?
2. Your rotation lives in Alertmanager, one route per person. A team of eight rotating weekly would need
   eight routes and eight intervals. Where else could the rotation live (the pager's own schedule, a paging
   service), and what would you lose or gain in testability?
3. A routing test proves the tree but not the clock. How would you test, in a pipeline, that a critical alert
   at 02:00 on a Sunday in your time zone reaches the right person?

## Reference

- [Alertmanager: configuration](https://prometheus.io/docs/alerting/latest/configuration/): the top route
  matches every alert; `continue` defaults to false, "it stops after the first matching child"; unmatched
  alerts stay at the root's receiver; `active_time_intervals` "will send notifications only when active, but
  otherwise acts normally", not inherited, not on the root; time ranges inclusive of the start, exclusive of
  the end, UTC without a location; `webhook_config` `url`, `send_resolved` default true; `group_by: ['...']`
  (Concepts, Parts 1–3). Read Dec 24; the lab runs Alertmanager 0.27.0.
- [Alertmanager CHANGELOG](https://github.com/prometheus/alertmanager/blob/main/CHANGELOG.md): time-based muting
  in 0.22.0 (2021-05-21), active time intervals in 0.24.0 (2022-03-24), location support in 0.25.0 (2022-12-22)
  (Concepts: time intervals; the release history itself is told in
  `oncall-reading-fatigue`). Read Dec 26.
- [Alertmanager README: amtool](https://github.com/prometheus/alertmanager/blob/main/README.md): `amtool
  config routes`, `amtool config routes test --tree --verify.receivers`, "returns error code 1 on mismatch";
  the config file `$HOME/.config/amtool/config.yml` and `alertmanager.url` (Concepts, Part 2).
- `amtool alert add --help` (Alertmanager 0.27.0 in pyite/host): labels as arguments, `--annotation`,
  `--start` and `--end` in RFC 3339 (Task 3).
- [Alertmanager 0.27.0 `api/v2/api.go`](https://github.com/prometheus/alertmanager/blob/v0.27.0/api/v2/api.go):
  "Ensure StartsAt is set", a missing start set to the end (Task 3, Implementation notes).
- [Google SRE book, ch. 6 "Monitoring Distributed Systems"](https://sre.google/sre-book/monitoring-distributed-systems/):
  every page should be actionable; what can wait is not a page (Concepts).
- [Google SRE book, ch. 11 "Being On-Call"](https://sre.google/sre-book/being-on-call/): "assuming week-long
  shifts", on call "one week every month", primary and secondary rotations (Scenario).
- [Prometheus: Alerting overview](https://prometheus.io/docs/alerting/latest/overview/): "Alerting with
  Prometheus is separated into two parts"; rules send alerts to an Alertmanager, which handles silencing,
  inhibition, aggregation and notifications (Introduction). Read Jan 1 2027.
- [kube-prometheus: `alertmanager-secret.yaml`](https://raw.githubusercontent.com/prometheus-operator/kube-prometheus/main/manifests/alertmanager-secret.yaml):
  the default route to receiver `Default`, a child route `severity = critical` to receiver `Critical`
  (Introduction). Read Jan 1 2027.
- [ntfy: publishing](https://docs.ntfy.sh/publish/): JSON publishing with a `topic` field, priority 5 (max,
  urgent), tags as emoji (`rotating_light`), the `http` action button and `clear` (Part 3).
- [Gitea API usage](https://docs.gitea.com/development/api-usage): basic authentication with a user name and
  password, the API reference at `/api/swagger` (Part 3: the ticket receiver).
- `docs/ITOPS_COMPONENTS.md` §2 (PYITE): pyite-pager's `?to=`, one page per firing notification, the log's
  `page` and `send` events, the ntfy message, the untested resolved case (Concepts, Part 3, Implementation
  notes).
- Captured for this workbook (Dec 24) in a throwaway `pyite/host` container on the CI laptop, running mon's
  own tools from `configs/mon.sh` with Alertmanager 0.27.0, Prometheus and pyite-pager: Parts 1 and 2.
  Part 3: a whole-lab dispatcher run with the real ntfy and Gitea (Dec 25, every check passing).
