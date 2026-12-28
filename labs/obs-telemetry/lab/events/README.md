# State changes to pages: on-change gNMI against a scraped FRR router

## Before you start

- `tel-lab-compare`: the same link through three pipelines, and what cadence decides. This lab starts with both earlier labs' pipelines in place.
- `auto-observability-alerts`: Prometheus alert rules, and Alertmanager's routes (which alert goes where) and receivers (who gets it).
- `snmp-scale-traps`: a Simple Network Management Protocol (SNMP) trap when a link goes down, the older way of hearing about a change at once.

## Scenario

When the `srl1`–`r1` link goes down, customers behind `srl1` lose `srv1` until it comes back. The on-call engineer should be paged within seconds. Both routers at the ends of the link know at once; the question is how fast each one's telemetry turns that into a page. `srl1` can push its state on change over the gRPC Network Management Interface (gNMI). `r1`, an FRRouting (FRR) router, can only be scraped.

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| cli1 | a customer's host | | eth1 192.168.1.10/24 → srl1 |
| srl1 | SR Linux, autonomous system (AS) 65001, a gNMI target | 10.255.0.1 | e1-1 192.168.1.1/24 → cli1, e1-2 10.0.1.0/31 → r1, e1-3 172.16.1.1/24 → collector |
| r1 | FRR, AS 65000, node_exporter, frr_exporter and snmpd | 10.255.0.3 | eth1 10.0.1.1/31 → srl1, eth2 10.0.2.0/31 → srl2, eth3 172.16.3.1/24 → collector |
| srl2 | SR Linux, AS 65002, a gNMI target | 10.255.0.2 | e1-1 10.0.2.1/31 → r1, e1-2 192.168.2.1/24 → srv1, e1-3 172.16.2.1/24 → collector |
| srv1 | a server | | eth1 192.168.2.10/24 → srl2 |
| collector | gnmic, Prometheus, Alertmanager, Grafana, the pager hook | | eth1 172.16.1.10/24 → srl1, eth2 172.16.2.10/24 → srl2, eth3 172.16.3.10/24 → r1 |

You pull the link from `r1`'s end, with `ip link set eth1 down`: the virtual cable's other end, `srl1`'s ethernet-1/2, loses its carrier as a real port would. The Border Gateway Protocol (BGP) session over the link drops with it, on both routers. The collector's own links to the routers stay up, so telemetry keeps flowing.

## Concepts for this lab

**On change.** An on-change subscription sends a value once when it subscribes, then again only when it changes, with the router's timestamp of the change ([gNMI specification](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md), §3.5.1.5.2, stream subscriptions). Nothing is sent while nothing happens, so on-change is both the quickest and the cheapest way to watch state.

The first full copy is not a courtesy. The specification says the target must first send updates for every path that matches, and only then send changes (§3.5.1.5.2). The effect: a collector that connects after a link went down still learns that it is down.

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

**Why a rule and a page are two programs, and why the page waits.** Prometheus's documentation draws the line itself: alerting rules are good at working out what is broken right now, but they are "not a fully-fledged notification solution", so the notifying is left to Alertmanager ([alerting rules](https://prometheus.io/docs/prometheus/latest/configuration/alerting_rules/)).

Alertmanager's own reason for grouping is an outage: when a network partition leaves many service instances unable to reach a database and each instance alerts on its own, hundreds of alerts can fire at once, and the person on call wants a single page that still says which instances were hit ([Alertmanager](https://prometheus.io/docs/alerting/latest/alertmanager/), "Grouping"). Its group wait is the price of that page: the first alert of a group is held so its neighbors can join it.

The same rules page also offers a setting that keeps an alert firing for a while after its condition was last met, which it says can prevent flapping alerts (alerts that fire, resolve and fire again). That cuts repeat pages; it doesn't make a flap that no scrape saw visible.

**The pager.** A small **webhook** (a web address that Alertmanager sends each notification to) on `collector` stands in for a paging service: it writes each notification Alertmanager sends, with the time it arrived. `pages` prints them.

## Part 1 — Watching the state

**Task 1.** On `collector`, subscribe on change to `srl1`'s link to `r1` and its BGP session with `r1`, writing every event to a file:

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

Then pull the link for 2 seconds, from `r1`:

```bash on:r1
ip link set eth1 down; sleep 2; ip link set eth1 up
```

And read what `srl1` said, one line per event, with its time:

```bash on:collector
jq -r '.[] | "\(.timestamp / 1e9 | strftime("%H:%M:%S")) \(.values | to_entries[0] | "\(.key | split("/") | last)=\(.value)")"' /var/log/tel-events.json
```

From this lab's dispatch capture, the recorded output of a test run (Dec 24, 2026, run 20261224-222855), a 2-second pull sent at 06:52:48.407 Coordinated Universal Time (UTC) (the times trimmed to seconds; the file has nanoseconds):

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

The first two lines are the values at subscription time; after that, only changes. In the capture's five timed pulls, srl1 stamped the link down 13 to 24 milliseconds after the time printed just before the `ip link` command (srl1's timestamps against r1's clock; the lab's containers share one host). The BGP session followed within 32 milliseconds.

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

## Part 2 — Pull the link and time the page

**Task 2.** Start Alertmanager with the pager as its receiver, then add two triggers to the events collector: one that posts an alert when the link goes down, one that resolves it when it comes up.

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

Then rewrite `events.yaml` with the processors and actions (the whole file is in the solution; here are the new parts, under the output and at the end):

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

```bash on:collector
gnmic-ctl restart events
```

| Part | Meaning |
|---|---|
| `condition` | a jq expression on the event as JSON; here one value, by its full name |
| `actions: [page]` | what to run when it holds, by name |
| `name: page` | gnmic 0.49 wants the action's own name inside it too: without it the output doesn't start (in the capture: `failed to init output`, `action type "http" missing name field`) |
| `body` | a Go template; `.Input` is the event, its `Tags` the path's keys and the target |
| `endsAt` in the past | tells Alertmanager the alert has ended: resolved |

Why the second trigger? Without it, the alert gnmic posts has no end, so Alertmanager keeps it firing for `resolve_timeout`, 5 minutes by default, and the same alert posted again by a second pull in that time is no news: no new page. An alert pushed from outside Prometheus has to be ended by whoever pushed it.

Pull the link for 10 seconds, from `r1`, then read the pages:

```bash on:r1
ip link set eth1 down; sleep 10; ip link set eth1 up
```

```bash on:collector
pages
```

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

## Part 3 — Scrape and evaluate every 5 seconds

`r1` dropped its BGP session with `srl1` at the same moment: by default FRR resets a directly connected external session as soon as the interface goes down, without waiting for the hold timer, the time BGP allows between messages from a neighbor ([RFC 4271 §4.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.2); `bgp fast-external-failover`, [FRR BGP](https://docs.frrouting.org/en/latest/bgp.html)). frr_exporter's `frr_bgp_peer_state` says 1 for Established and 0 for down. A Prometheus rule can page on it, at the next scrape and the next evaluation.

**Task 3.** Scrape `r1`'s frr_exporter every 5 seconds, evaluate a rule every 5 seconds, and pull the link again, for 20 seconds:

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

Wait until `prom 'frr_bgp_peer_state'` shows both peers at 1 again (after Part 2's pull, BGP took 13 seconds to come back in the capture), then:

```bash on:r1
ip link set eth1 down; sleep 20; ip link set eth1 up
```

```bash on:collector
pages | tail -4
```

From the dispatch capture, three pulls with these settings, seconds from the time printed on r1 before the pull to each page's arrival in `pages`:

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

## Part 4 — The flap the gauge didn't see

A 2-second **flap** (a link that goes down and comes back) is shorter than the 15 seconds between two scrapes of `r1`'s node_exporter. Its gauge `node_network_carrier` (1 with a carrier, 0 without) is read once per scrape, so a short loss of carrier can fall between two reads and never show.

Counters keep a trace: `node_network_carrier_changes_total` counts every change the kernel saw, so it rises by 2 even if no scrape caught the link down. It says that something happened, and roughly when (between two scrapes), but not how long the link was down. srl1's on-change events, in Part 1, said both, to the millisecond.

**Task 4.** Add a rule that pages on the counter, then flap the link for 2 seconds:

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

```bash on:r1
ip link set eth1 down; sleep 2; ip link set eth1 up
```

```bash on:collector
sleep 40; pages | tail -3
prom 'node_network_carrier_changes_total{job="r1-node", device="eth1"}'
```

LinkFlapFRR arrives at the 15-second scrape after the flap, plus the evaluation (this group uses the global 15 s): 3.7 seconds after the flap in the capture, a lucky draw, since the scrape and the evaluation can add up to 30 seconds. In the same capture, `min_over_time(node_network_carrier{job="r1-node", device="eth1"}[1m])` stayed 1: no scrape saw the carrier gone.

What the scraped router can't tell you, other tools can, and other modules teach:

- **BGP Monitoring Protocol (BMP)**: FRR's `bgpd` pushes Peer Down and Peer Up as they happen, with the router's own time (`inet-bmp-monitoring`, and `auto-telemetry-frr` catches a 2-second flap with it).
- **Syslog**: FRR logs a neighbor going down as it happens; `obs-logs` carries those lines to a store you can alert on.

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

Pull has one thing push lacks: a target that stops answering shows `up` = 0 at the next scrape. A quiet on-change stream means either "nothing changed" or "the stream is dead", and only gnmic's log says which.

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

## Implementation notes

- **srl1 tells the change itself.** The events subscription is `on-change`: srl1 sends a value when it changes, stamped with its own time, and nothing in between ([gNMI specification](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md) §3.5.1.5.2). In the capture's five timed pulls, srl1 stamped the link down 13 to 24 milliseconds after the pull.
- **Names carry the YANG module.** With `json_ietf`, each value is named like `/srl_nokia-interfaces:interface/oper-state`, and the triggers' jq conditions have to match those names exactly (Part 1).
- **No rule between the event and the page.** gnmic's `http` action posts straight to Alertmanager's API ([gnmic event-trigger](https://gnmic.openconfig.net/user_guide/event_processors/event_trigger/), [Alertmanager alerts API](https://prometheus.io/docs/alerting/latest/alerts_api/)); Prometheus isn't in the path, so only Alertmanager's `group_wait` stands between the change and the page. The link-up trigger sends an `endsAt` in the past to resolve the alert; without it, the alert stays firing for `resolve_timeout`.
- **SR Linux's BGP comes back slower than the link.** In the capture it took 13 seconds to reach Established again after the 2- and 10-second pulls, and 23 seconds after the 20-second ones.
- **On FRR.** `tel-events-frr` has no on-change: every page there waits for a scrape, a rule evaluation and `group_wait`, the path this lab's Part 3 times for `r1`.

## Summary

- An on-change subscription sends every value once, then only changes, each with the router's time of the change. It is quiet while nothing happens.
- You turned srl1's link state into a page without a rule in between: gnmic's trigger posts straight to Alertmanager, and the page came about 1 second after the pull, nearly all of it Alertmanager's group wait.
- An alert pushed from outside Prometheus has to be ended by whoever pushed it, or it stays firing for 5 minutes by default and a second failure in that time pages nobody.
- A page from a scraped router waits for the next scrape, then the next rule evaluation, then the group wait: 2.4 to 6.8 seconds here, with both intervals at 5 seconds.
- SR Linux took 13 to 23 seconds to bring BGP back after the link returned, so a BGP alert outlasts the link failure.
- A gauge read once per scrape can miss a 2-second flap. A counter of carrier changes keeps the evidence, but not when it happened or for how long.
- Only srl1's on-change events gave both edges of the flap, so only they say how long the link was down.
- A quiet on-change stream means either that nothing changed or that the stream is dead; a scraped target that stops answering shows it at the next scrape.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| On-change subscription | One that sends each value once, then again only when it changes | Concepts for this lab |
| Target-defined mode | The router picks on-change or sampling for each leaf | Concepts for this lab |
| Event trigger | A gnmic processor that runs an action when a condition holds | Concepts for this lab |
| Action | What a trigger runs, here a web request to Alertmanager | Concepts for this lab |
| Alert rule | An expression Prometheus evaluates on a clock, and that fires when it is true | Concepts for this lab |
| Evaluation interval | How often Prometheus runs its rules | Concepts for this lab |
| Group wait | How long Alertmanager holds a new group's first notification so others can join it | Concepts for this lab |
| Resolve timeout | How long an alert without an end stays firing, 5 minutes by default | Concepts for this lab |
| Webhook | A web address that Alertmanager sends each notification to | Concepts for this lab |
| Flap | A link that goes down and comes back | Part 4 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check tel-lab-events
```

## Security lens

- **Alertmanager's API takes alerts from anyone who can reach it.** Here it listens on 127.0.0.1 only, so only programs on `collector` can post. On a shared network, a stranger who reaches port 9093 can page your on-call team at 3 a.m., or post a resolution that silences a real alert.
- **A page is only as good as its labels.** The trigger copies `source` and `interface` from the event. Check what a template puts into an alert before trusting it to route pages: a wrong label sends the page to the wrong team, or groups it away.
- **The flap counter is a defense too.** A link that keeps flapping can be a failing optic or someone unplugging a cable. `increase(...carrier_changes_total[...])` catches flaps that every gauge misses.

## Further consideration

1. The gNMI page depends on gnmic being up. What would you add so that a dead events collector is itself a page?
2. The FRR page waits for the scrape and then the evaluation. Which of the two could you shorten without scraping `r1` more often, and what does it cost Prometheus?
3. BGP took 13 to 23 seconds to come back after the link did, in the capture. Which side's timer decides that here, and would you want the page to stay on until then?

## Background

The requirement that an on-change subscription starts with a full copy was spelled out in version 0.2.2 of the gNMI specification, of March 7, 2017, which added "clarifications" of on-change subscriptions and the initial sync ([gNMI specification](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md), revision history).

## Reference

- [gNMI specification](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md): §3.5.1.5.2, on-change subscriptions, the initial updates and target-defined mode (Concepts, Part 1); §7, revision history, v0.2.2 (Background).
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
