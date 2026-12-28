# Dashboards as code

## Before you start

- `auto-observability-exporter`: the Border Gateway Protocol (BGP) metrics the second panel shows.
- From the labs before it: queries and label matchers in the Prometheus Query Language (PromQL), recording rules that store bits per second, and Grafana with Prometheus as its data source. This lab uses all three without explaining them again.

## Scenario

Prometheus on `monitor` holds bits per second for every router interface (lab 2) and `r1`'s BGP session state from your own exporter (lab 3), and Grafana has Prometheus as its data source (lab 1). Nobody can see any of it at a glance. In this lab you build a Grafana dashboard with a router selector, a traffic panel and a BGP panel, through Grafana's HyperText Transfer Protocol (HTTP) Application Programming Interface (API), run one of its panel queries the way Grafana does, and then turn the dashboard into a file that Grafana loads at start-up: a dashboard as code.

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| `monitor` | Prometheus `127.0.0.1:9090`, Grafana `127.0.0.1:3000`, helpers `prom` and `gapi` | — | `eth1` `192.168.1.10/24` → `r1` |
| `r1` | FRRouting (FRR); `node_exporter` `:9100`, `frr_metrics.py` `:9500` | `10.255.0.1/32` | `eth1` → `r2`; `eth2` → `r3`; `eth3` → `monitor` |
| `r2` | FRR; `node_exporter` `:9100` (with the textfile collector) | `10.255.0.2/32` | `eth1` → `r1`; `eth2` → `r3` |
| `r3` | FRR; `node_exporter` `:9100` | `10.255.0.3/32` | `eth1` → `r1`; `eth2` → `r2` |

## Concepts for this lab

### A dashboard is a JSON document

If a dashboard only existed as opaque rows inside a database, you could never review a colleague's query change in Git, roll back a broken edit cleanly, or reproduce the same view on a second Grafana server. Grafana avoids that by representing everything you see on a dashboard as one declarative JavaScript Object Notation (JSON) document, the **dashboard model**. Clicking in the editor only edits that document.

Knowing which fields control identity, layout, and formatting lets you automate and review dashboards safely. The parts this lab uses:

| Field | What it holds | Here |
|---|---|---|
| `uid` | a stable identifier, part of the dashboard's Uniform Resource Locator (URL) | `routers` → `/d/routers/routers` |
| `title`, `time`, `refresh` | the name, the default time range, how often panels re-query | `now-15m` to `now`, every `10s` |
| `templating.list` | **variables**, the drop-downs at the top | `router` |
| `panels` | the boxes: type, position, data source, queries, display options | a time series (a graph) and a stat (one large number) |
| `panels[].targets` | each panel's queries, in the data source's language | PromQL |
| `panels[].fieldConfig.defaults.unit` | how to print the numbers | `bps` |
| `schemaVersion` | which version of the model, so newer Grafanas can migrate it | `39` |

### Variables

Without variables, monitoring three routers would mean maintaining three copy-pasted dashboards, and monitoring five hundred routers would be unmanageable: every time you fixed a PromQL query or unit, you would have to edit hundreds of copies, and any copy you missed would differ from the rest. A **variable** turns one dashboard into many. `router` is a *query* variable: Grafana fills its drop-down by asking Prometheus `label_values(up{job="routers"}, router)`, which returns every value the `router` label has on that metric: `r1`, `r2`, `r3` ([Grafana: Prometheus template variables](https://grafana.com/docs/grafana/latest/datasources/prometheus/template-variables/)).

A panel query then says `{router=~"$router"}`. Grafana replaces `$router` with the selection before sending the query; with **All** or several values selected it writes a regular expression (`r1|r3`), which is why the matcher is `=~`, not `=`. Add a fourth router to `prometheus.yml` and it appears in the drop-down without touching the dashboard.

### Units are a panel's job

Prometheus returns bare numbers; it doesn't know that `7429.03` is bits per second. Prometheus's naming guidance says that Prometheus has no units hard coded and that, for better compatibility, base units should be used ([Prometheus: metric and label naming](https://prometheus.io/docs/practices/naming/)); presenting a number readably is left to the display layer. The panel's **unit** does that formatting: `bps` prints `7.43 kb/s`, picks kilo, mega or giga by itself, and labels the axis. The trade-off is that a misconfigured unit fails silently: get it wrong (`Bps`, bytes per second) and every graph is off by a factor of 8 while looking perfectly reasonable.

### Grafana queries Prometheus for every panel

A panel stores a query, not data. Each time a dashboard loads or refreshes, Grafana sends each panel's query to its data source with the dashboard's time range, through `POST /api/ds/query`, and draws the answer. So ten people with a 10-second refresh on a 20-panel dashboard send 1,200 queries a minute to Prometheus (10 × 20 × 6). That is one more reason to point panels at recording rules (lab 2).

```mermaid
sequenceDiagram
  participant B as browser or gapi
  participant G as Grafana
  participant P as Prometheus
  B->>G: GET /api/dashboards/uid/routers
  G-->>B: dashboard JSON
  B->>G: POST /api/ds/query (panel 1, $router=r1)
  G->>P: query …{router=~"r1"}
  P-->>G: 3 series
  G-->>B: data frames
```

<details class="deeper"><summary>Going deeper: time ranges, step and $__rate_interval</summary>

A time-series panel doesn't ask Prometheus for every sample. It asks for one value every **step**
seconds across the time range (Prometheus's `query_range`), and Prometheus evaluates the expression
at each step. Grafana picks the step from the time range and the panel's width in pixels (its
maximum number of data points), and exposes it as `$__interval`: the longer the range, the larger
the step. 7 days drawn across about 1,000 points gives a step of about 10 minutes (604,800 s ÷ 1,000).

That interacts with `rate()`. A fixed `[1m]` window over a 7-day view samples one minute in every
ten and skips the rest, so a burst between steps is never drawn. Grafana's
**`$__rate_interval`** fixes that for `rate()` and `increase()`: it is the larger of
`$__interval` plus the data source's scrape interval, and four times the scrape interval. The
window then always holds at least four samples and always covers the whole step.

This series'
panels use a recording rule with a fixed one-minute window instead, which is fine for the short
ranges it shows; for long ranges, a rule with a longer window or `$__rate_interval` on raw
counters is the right choice.

Panels also have a **min interval** setting; set it to the scrape interval so Grafana never asks
for a step shorter than the data can support. Make sure the Prometheus data source's own scrape
interval setting matches your actual Prometheus configuration too: if Grafana defaults to 15 seconds
while Prometheus scrapes every 60 seconds, the computed rate interval will be too narrow to hold two
samples and panels will draw gaps or report no data.

</details>

### Two places a dashboard can live

A dashboard saved through the editor or the API lives in Grafana's own database (SQLite here). That is convenient for quick exploration during an incident, and it keeps a local version history, but it has no peer review, no diff, and no way back if the database is lost.

A **provisioned** dashboard is loaded from a JSON file by a **dashboard provider**, a YAML Ain't Markup Language (YAML) file in `/etc/grafana/provisioning/dashboards/` that names a folder to read ([Grafana: provisioning](https://grafana.com/docs/grafana/latest/administration/provisioning/)). The file is the truth: it goes in version control with the router configurations, and changes go through review like any other code. The trade-off is a slightly slower edit loop: you prototype in the browser, export the JSON, and commit it. That is the discipline of **dashboards as code**.

## Part 1 — Building the dashboard

```mermaid
flowchart TD
  D["dashboard routers"] --> V["variable router<br/>label_values(up, router)"]
  D --> P1["panel 1: time series<br/>unit bps"]
  D --> P2["panel 2: stat<br/>sum(frr_bgp_peer_up)"]
  V -->|"$router"| P1
```

**Predict:** the traffic panel queries `instance_device:node_network_transmit_bits:rate1m{router=~"$router"}` and the router selector starts at **All**. How many lines will the panel draw?

**Task 1.** On `monitor`, write the dashboard model to `/root/routers.json` and create it through Grafana's API. `POST /api/dashboards/db` takes `{"dashboard": …, "overwrite": true}`; `jq` wraps the file in that envelope.

```bash on:monitor
cat > /root/routers.json <<'JSON'
{
  "uid": "routers",
  "title": "Routers",
  "time": {"from": "now-15m", "to": "now"},
  "refresh": "10s",
  "schemaVersion": 39,
  "templating": {"list": [{
    "name": "router", "label": "Router", "type": "query",
    "datasource": {"type": "prometheus", "uid": "prom"},
    "query": {"query": "label_values(up{job=\"routers\"}, router)", "refId": "routerVar"},
    "definition": "label_values(up{job=\"routers\"}, router)",
    "refresh": 1, "multi": true, "includeAll": true,
    "current": {"text": "All", "value": "$__all"}
  }]},
  "panels": [
    {"id": 1, "type": "timeseries", "title": "Traffic sent per interface",
     "gridPos": {"x": 0, "y": 0, "w": 16, "h": 9},
     "datasource": {"type": "prometheus", "uid": "prom"},
     "fieldConfig": {"defaults": {"unit": "bps"}, "overrides": []},
     "targets": [{"refId": "A",
       "expr": "instance_device:node_network_transmit_bits:rate1m{router=~\"$router\"}",
       "legendFormat": "{{router}} {{device}}"}]},
    {"id": 2, "type": "stat", "title": "BGP sessions up (r1's view)",
     "gridPos": {"x": 16, "y": 0, "w": 8, "h": 9},
     "datasource": {"type": "prometheus", "uid": "prom"},
     "fieldConfig": {"defaults": {"unit": "none"}, "overrides": []},
     "targets": [{"refId": "A", "expr": "sum(frr_bgp_peer_up)"}]}
  ]
}
JSON
jq '{dashboard: ., overwrite: true}' /root/routers.json | gapi /api/dashboards/db -X POST -d @-
echo
```

```text
{"folderUid":"","id":1,"slug":"routers","status":"success","uid":"routers","url":"/d/routers/routers","version":1}
```

List what Grafana now has, and read the dashboard's metadata:

```bash on:monitor
gapi '/api/search?type=dash-db' | jq -c '.[] | {uid, title, url}'
gapi /api/dashboards/uid/routers | jq -c '.meta | {provisioned, version, updatedBy, url}'
```

```text
{"uid":"routers","title":"Routers","url":"/d/routers/routers"}
{"provisioned":false,"version":1,"updatedBy":"admin","url":"/d/routers/routers"}
```

```show
title: Loading the dashboard you just created
text: "What opening /d/routers/routers asks of Grafana and Prometheus. Here gapi sends the calls by hand, with All routers selected."
simplifies: "gapi stands in for the browser; panel 2's query, the time range and the 10 s refresh that repeats panel 1's query are left out; five of the seven frames shown."
scene:
  type: ladder
  from: "auto-observability-dashboards, throwaway run Dec 19 (Grafana 11.0.8): gapi and tcpdump on lo"
  parties: [{gapi: you (gapi)}, {grafana: Grafana :3000}, {prom: Prometheus :9090}]
simulate:
  - caption: "First the dashboard itself: Grafana reads the JSON from its own database. Prometheus isn't asked."
    send:
      - {from: gapi, to: grafana, label: GET /api/dashboards/uid/routers}
      - {from: grafana, to: gapi, label: "Routers, version 1", at: 0.8}
  - caption: "The router drop-down: label_values(up{job=\"routers\"}, router) becomes a label-values call, which Grafana passes on to Prometheus."
    send:
      - {from: gapi, to: grafana, label: "GET …/resources/api/v1/label/router/…"}
      - {from: grafana, to: prom, label: "GET /api/v1/label/router/values", at: 0.7, pdu: {proto: HTTP GET, path: /api/v1/label/router/values, "match[]": "up{job=\"routers\"}"}}
      - {from: prom, to: grafana, label: '["r1","r2","r3"]', at: 1.4}
      - {from: grafana, to: gapi, label: '["r1","r2","r3"]', at: 2.1}
    mark: {gapi: "router: All"}
  - caption: "Panel 1's query, with $router as r1|r2|r3: Grafana sends the PromQL to Prometheus and gets one series per router interface back."
    send:
      - {from: gapi, to: grafana, label: POST /api/ds/query}
      - {from: grafana, to: prom, label: "query …rate1m{router=~\"r1|r2|r3\"}", at: 0.7}
      - {from: prom, to: grafana, label: 7 series, at: 1.4}
      - from: grafana
        to: gapi
        label: 7 data frames
        at: 2.1
        pdu: {proto: data frames, r1 eth1: "1090.47", r1 eth3: "18474.33", r2 eth1: "5478.69", r3 eth1: "5335.27", r3 eth2: "204.36", unit: "null"}
  - caption: "Every number on the panel was scraped across the lab's links seconds earlier. Grafana itself stored none of them."
    mark: {prom: "scraped every 5 s"}
```

### What happened

Grafana stored the document in its database and gave it version 1. Save it again and it becomes version 2, with the old one kept in the dashboard's history. `provisioned: false` says it came from the API or the editor, not a file. The `id` (1) is a database row number and differs between Grafana servers; the `uid` (`routers`) is yours and stays the same everywhere, which is why links and the next task use it. To the Predict: seven lines, one per router interface, because **All** expands to `r1|r2|r3` and the regular expression matches every router.

**In the browser.** [Open Grafana](web:monitor:3000) (user `admin`, the lab's password `pyite-lab`), then **Dashboards → Routers**. Pick `r1` in the **router** drop-down and the panel keeps three lines; run the **Small traffic** test in **Tests** and watch `r1 eth3` and `r3 eth1` climb within a refresh or two. Hover a line: the value is in bits per second because of the panel's `bps` unit, the subject of Part 2.

```quiz
question: "Why do links and later tasks use the dashboard's uid rather than its id?"
choices:
  - text: "The uid is chosen by you and is the same on every Grafana server; the id is a database row number"
    correct: true
    why: "The id differs between servers, so anything that must survive a rebuild uses the uid."
  - text: "The id changes every time you save"
    why: "Saving changes the version; the id is fixed per database, but not across servers."
  - text: "The API only accepts uids"
    why: "Some endpoints take ids; the uid is preferred because it's portable."
```

```quiz
question: "With the router selector at All, why does the traffic panel draw seven lines?"
choices:
  - text: "All expands to r1|r2|r3, and the regular expression matches every router's interfaces"
    correct: true
    why: "Seven interface series across the three routers all match router=~\"r1|r2|r3\"."
  - text: "Grafana draws one line per scrape target"
    why: "Lines are per series returned by the query, not per target."
  - text: "Seven is the panel's maximum"
    why: "There's no such cap; seven series exist."
```

## Part 2 — Running a panel's query

When the page draws a panel, it sends the panel's query to `/api/ds/query`. Do what the page does: send the traffic panel's query, with `$router` set to `r1`, yourself.

**Predict:** the panel's unit is `bps`, and this time you ask Grafana, which stores the panel, not Prometheus. Will the `unit` field in Grafana's answer say `bps`?

```bash on:monitor
cat > /tmp/q.json <<'JSON'
{"from": "now-5m", "to": "now",
 "queries": [{"refId": "A", "datasource": {"uid": "prom"}, "instant": true,
   "expr": "instance_device:node_network_transmit_bits:rate1m{router=~\"r1\"}",
   "legendFormat": "{{router}} {{device}}"}]}
JSON
gapi /api/ds/query -X POST -d @/tmp/q.json | jq -c '.results.A.frames[] | {series: .schema.fields[1].config.displayNameFromDS, value: .data.values[1][0], unit: .schema.fields[1].config.unit}'
```

```text
{"series":"r1 eth1","value":1135.7503909233064,"unit":null}
{"series":"r1 eth2","value":1125.8591221498964,"unit":null}
{"series":"r1 eth3","value":18852.903741954255,"unit":null}
```

```show
title: Where the unit is applied
text: "Prometheus returns bare numbers, and so does Grafana's /api/ds/query: the panel's unit formats them in the browser."
simplifies: "One of the three frames of the run in this README; the query's time range and the frame's time column are left out."
scene:
  type: ladder
  from: "auto-observability-dashboards, Part 2 /api/ds/query output in this README (Grafana 11.0.8)"
  parties: [{browser: browser (panel 1)}, {grafana: Grafana :3000}, {prom: Prometheus :9090}]
simulate:
  - caption: "The page sends panel 1's query, with $router set to r1, to Grafana's /api/ds/query."
    send:
      - {from: browser, to: grafana, label: POST /api/ds/query, pdu: {proto: HTTP POST, path: /api/ds/query, expr: "…transmit_bits:rate1m{router=~\"r1\"}", instant: "true"}}
  - caption: "Grafana translates it into a Prometheus query. Prometheus answers with a time and a number for each series."
    send:
      - {from: grafana, to: prom, label: instant query, at: 0}
      - {from: prom, to: grafana, label: "r1 eth3: 18852.903741954255", at: 0.7}
  - caption: "Grafana hands back a data frame, its table of names and values: the series name from legendFormat and the number 18852.90. Its unit field is null."
    send:
      - {from: grafana, to: browser, label: "frame r1 eth3", pdu: {proto: data frame, series: r1 eth3, value: "18852.903741954255", unit: "null"}, new: [unit]}
  - caption: "Only the browser knows the panel's fieldConfig says unit bps, so it prints 18.9 kb/s and picks kilo, mega or giga by itself. With Bps (bytes per second) the same number would be off by a factor of 8."
    mark: {browser: "unit bps: 18.9 kb/s"}
```

### What happened

Grafana translated the panel's query into a Prometheus call, and returned **data frames**: columns of times and values, with the series name built from the `legendFormat` (`{{router}} {{device}}` became `r1 eth3`). The unit is `null` because units live in the panel, not the data: the browser applies `bps` when it draws, turning `18852.90` into `18.9 kb/s`. `eth3`, the interface that faces `monitor`, is again the busiest: it carries the scrapes.

```quiz
question: "The panel's unit is bps, but the query's answer has unit null. Where is bps applied?"
choices:
  - text: "In the browser, when the panel draws the values"
    correct: true
    why: "Units belong to the panel, not the data; 18852.90 becomes 18.9 kb/s on screen."
  - text: "In Prometheus, which converts the values"
    why: "Prometheus returns plain numbers; it knows nothing of the panel's unit."
  - text: "In the recording rule, which multiplies by 8"
    why: "The rule produced bits per second as a number; the label bps is still the panel's."
```

```quiz
question: "Where did the series name r1 eth3 in the returned data frame come from?"
choices:
  - text: "The panel's legendFormat {{router}} {{device}}, filled from each series' labels"
    correct: true
    why: "Grafana builds display names from labels using the panel's legend template."
  - text: "Prometheus names series after interfaces"
    why: "Prometheus series have labels, not display names."
  - text: "The recording rule's name"
    why: "The rule name is the metric name; the display name comes from legendFormat."
```

## Part 3 — Keeping it as code

**Predict:** after this task the dashboard comes from a file. What will Grafana answer if you then `POST` a changed version through the API, as in Task 1?

**Task 2.** Export the dashboard to `/var/lib/grafana/dashboards/routers.json` (without the database's `id` and `version`), write a dashboard provider for that folder, delete the database copy, and restart Grafana so it reads the new provider.

```bash on:monitor
gapi /api/dashboards/uid/routers | jq '.dashboard | del(.id, .version)' >/tmp/routers.json
[ -s /tmp/routers.json ] && jq -e .uid /tmp/routers.json >/dev/null && mv /tmp/routers.json /var/lib/grafana/dashboards/routers.json
cat > /etc/grafana/provisioning/dashboards/pyite.yaml <<'YML'
apiVersion: 1
providers:
  - name: pyite
    type: file
    allowUiUpdates: false
    options:
      path: /var/lib/grafana/dashboards
YML
gapi /api/dashboards/uid/routers -X DELETE; echo
pkill -x grafana; for i in $(seq 50); do pgrep -x grafana >/dev/null || break; sleep 0.2; done
grafana server --homepath /usr/share/grafana --config /etc/grafana/grafana.ini >/var/log/grafana/stdout.log 2>&1 &
for i in $(seq 60); do gapi /api/health | grep -q '"database": "ok"' && break; sleep 1; done
sleep 3
gapi /api/dashboards/uid/routers | jq -c '.meta | {provisioned, provisionedExternalId, version}'
```

```text
{"id":1,"message":"Dashboard Routers deleted","title":"Routers"}
{"provisioned":true,"provisionedExternalId":"routers.json","version":1}
```

The first `for` loop waits, for up to 10 seconds, until the old `grafana` has exited, so the new one does not start while the old one still holds its port or socket.

Now try what the Predict asked, and edit the file instead:

```bash on:monitor
gapi /api/dashboards/uid/routers | jq '.dashboard.title = "x" | {dashboard: .dashboard, overwrite: true}' | gapi /api/dashboards/db -X POST -d @-; echo
jq '.title = "Routers (from file)"' /var/lib/grafana/dashboards/routers.json >/tmp/r.json && mv /tmp/r.json /var/lib/grafana/dashboards/routers.json
gapi /api/admin/provisioning/dashboards/reload -X POST; echo
gapi /api/dashboards/uid/routers | jq -c '{title: .dashboard.title, version: .meta.version}'
```

```text
{"message":"Cannot save provisioned dashboard"}
{"message":"Dashboards config reloaded"}
{"title":"Routers (from file)","version":2}
```

### What happened

The same `uid` came back, now with `provisioned: true` and the file it came from. Grafana refused the API save: with `allowUiUpdates: false` the file is the only way to change it, so the dashboard can't drift from what is in version control. Editing the file and calling the reload API picked the change up without a restart.

In the browser the dashboard now says it is provisioned, and **Save** offers only to copy the JSON. A new *provider*, though, is read only at start-up, which is why the task restarted Grafana. In a real team the file goes through review like a router configuration, and a pipeline copies it to every Grafana server.

```show
title: Dashboards as code, one change
text: "The file is the source; Grafana refuses a save through its API and reloads the file instead. The calls of Part 3, in order."
simplifies: "The calls and answers of the run in this README; the dashboard JSON itself and the restart that loaded the provider are left out."
scene:
  type: ladder
  from: "auto-observability-dashboards, Part 3 gapi output in this README (Grafana 11.0.8)"
  parties: [{gapi: you (gapi)}, {grafana: Grafana :3000}, {file: routers.json}]
start:
  mark: {file: "provisioned"}
simulate:
  - caption: "You try to save a changed copy through the API, as in Task 1. allowUiUpdates is false, so Grafana refuses: the file is the only way to change it."
    send:
      - {from: gapi, to: grafana, label: "POST /api/dashboards/db (title x)"}
      - {from: grafana, to: gapi, label: "Cannot save provisioned dashboard", color: "#c92a2a", at: 0.8}
  - caption: "Instead you edit the file: jq sets its title to \"Routers (from file)\". Grafana also checks the folder for changes by itself; the next call makes it look at once."
    mark: {file: "Routers (from file)"}
  - caption: "The reload call makes Grafana's file loader (the dashboard provider) read its folder again."
    send:
      - {from: gapi, to: grafana, label: "POST …/provisioning/dashboards/reload"}
      - {from: grafana, to: file, label: read /var/lib/grafana/dashboards, at: 0.7}
      - {from: grafana, to: gapi, label: "Dashboards config reloaded", at: 1.4}
  - caption: "Grafana's copy now has the file's title, and its version went from 1 to 2."
    send:
      - {from: gapi, to: grafana, label: "GET /api/dashboards/uid/routers"}
      - {from: grafana, to: gapi, label: "Routers (from file), version 2", color: "#2b8a3e", at: 0.8}
    mark: {grafana: version 2}
```

<details class="deeper"><summary>Going deeper: provider options, id and uid, and versions</summary>

**The provider file** accepts more options than this lab uses: `updateIntervalSeconds` (how often
Grafana rescans the folder; a changed file is picked up without a restart once the provider
exists), `disableDeletion` (whether removing a file deletes the dashboard),
`foldersFromFilesStructure` (subfolders become Grafana folders) and `allowUiUpdates`. With
`allowUiUpdates: false`, the editor refuses to save, so the file stays the only truth.

**`id` versus `uid`.** `id` is a number Grafana's database assigns, different on every Grafana;
`uid` is yours and travels with the file. Links, alert rules and the API use the `uid`, which is
why the export drops `id` and keeps `uid`.

**`version`** counts saves in Grafana's database. For a provisioned dashboard, Grafana ignores the
`version` in the file, even when it is lower than the one in the database, and overwrites the
database copy from the file. The number in the file therefore means nothing, which is one more
reason to drop `version` when the file, not the database, is the truth.

</details>

```quiz
question: "After provisioning with allowUiUpdates: false, you POST a changed dashboard through the API. What happens?"
choices:
  - text: "Grafana refuses the save, because the file is the only way to change it"
    correct: true
    why: "That prevents drift between Grafana and the version-controlled file."
  - text: "Grafana saves it and overwrites the file"
    why: "Grafana never writes provisioned files."
  - text: "Grafana saves it as version 2 alongside the file"
    why: "With allowUiUpdates off, no save is accepted for a provisioned dashboard."
```

```quiz
question: "Why did Task 2 restart Grafana, while later file edits needed only the reload API?"
choices:
  - text: "A new provider is read only at start-up; an existing provider's folder can be re-read with a reload call"
    correct: true
    why: "Providers are configuration; dashboards in their folders are content they reload."
  - text: "Restarts are needed to delete the database copy"
    why: "The delete was an API call; the restart was for the new provider."
  - text: "The reload API didn't exist until after the restart"
    why: "It exists all along; it just can't add a provider."
```

## Security lens

- Anyone with Grafana's admin login can read every data source and run any query through `/api/datasources/proxy/…`, even if Prometheus itself is unreachable for them. Grafana's credentials are Prometheus's credentials.
- Dashboard JSON can carry HyperText Markup Language (HTML) in text panels and links to anywhere. A dashboard imported from the internet deserves the review a script would get.
- Notice it: `gapi '/api/search?type=dash-db'` lists every dashboard; `.meta.updatedBy` and the dashboard's version history say who changed what.
- Stop it: give people the Viewer role, keep dashboards provisioned with `allowUiUpdates: false`, and use an API service account token with the least role instead of the admin password.

## Summary

- A dashboard is one JSON document: its identity, time range, variables and panels. Clicking in the editor only edits that document.
- A variable turns one dashboard into many. The router selector is filled from the values of a label, so a new router appears in it without a change to the dashboard.
- A panel stores a query, not data. Every load and refresh sends the query to Prometheus again, which is one more reason to query recording rules.
- The unit belongs to the panel and is applied in the browser. A wrong unit fails silently: bits read as bytes are off by a factor of 8.
- Use the dashboard's uid in links and code. The id is a database row number and differs between Grafana servers.
- You created the dashboard through the API, ran a panel's query as the page does, and then moved the dashboard into a file.
- Once it was provisioned, Grafana refused a save through the API: with updates from the interface off, the file is the only way to change the dashboard.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Dashboard model | The JSON document that holds everything you see on a dashboard | A dashboard is a JSON document |
| Panel | One box on a dashboard: its type, position, data source, queries and display options | A dashboard is a JSON document |
| Uid | The stable identifier you choose, the same on every Grafana server | A dashboard is a JSON document |
| Variable | A drop-down whose selection is written into the panels' queries | Variables |
| Unit | The panel setting that says how to print a number | Units are a panel's job |
| Step | The time between the points a graph asks Prometheus for | Grafana queries Prometheus for every panel |
| Data frame | Grafana's table of names, times and values, returned for a query | Part 2 |
| Dashboard provider | A file that names a folder of dashboards for Grafana to load | Two places a dashboard can live |
| Provisioned dashboard | A dashboard loaded from a file, which is then its source of truth | Two places a dashboard can live |
| Dashboards as code | Keeping dashboard files in version control and changing them through review | Two places a dashboard can live |

## Verify

```console
labctl check auto-observability-dashboards
```

## Further consideration

1. A provisioned dashboard can't be saved from the editor. How would a team still let engineers experiment in the browser and get their changes into the file?
2. The `router` variable reads `up{job="routers"}`. What happens to the drop-down while a router is down for an hour, and would `label_values(router)` over all metrics behave better?
3. Your dashboard has two panels. Which panels would an on-call engineer want first on a network of 500 routers, and which would you leave off so the page stays fast?

## Background

Grafana started as one engineer's answer to dashboards he found hard to build. Its creator, Torkel Ödegaard, has written that he loved how Kibana 3, a dashboard tool for logs in Elasticsearch, let you build dashboards, but found it too visually noisy for graphs of time series, and found the nested query expressions of Graphite, an older time series tool, hard to read and edit. Grafana's first version came out in 2014. Its graph panel started as a fork of Kibana's histogram panel and spoke only to Graphite, and he wrote a parser for Graphite's query language so the editor could show a query step by step ([Ödegaard, 2019](https://grafana.com/blog/2019/09/03/the-mostly-complete-history-of-grafana-ux/)).

The company behind the project, Grafana Labs, was founded in 2014 as Raintank, to build a business around the open-source project ([Grafana Labs, 2024](https://grafana.com/blog/the-story-of-grafana-documentary-the-business-of-open-source/)).

## Reference

- Torkel Ödegaard, ["The (Mostly) Complete History of Grafana UX"](https://grafana.com/blog/2019/09/03/the-mostly-complete-history-of-grafana-ux/), Grafana Labs blog, 2019: Kibana 3 as the starting point and its visual noise, Graphite's nested expressions, Grafana v1 in 2014, the graph panel forked from Kibana's histogram panel with Graphite support only, the Graphite query parser (Background).
- Michelle Tan, ["'The Story of Grafana' documentary: The business of open source"](https://grafana.com/blog/the-story-of-grafana-documentary-the-business-of-open-source/), Grafana Labs blog, 19 January 2024: Grafana Labs founded in 2014 as Raintank to build a sustainable business around the open-source project (Background).
- [Grafana: dashboard JSON model](https://grafana.com/docs/grafana/latest/dashboards/build-dashboards/view-dashboard-json-model/): fields of the model (Concepts, Task 1)
- [Grafana: dashboard JSON model](https://grafana.com/docs/grafana/latest/visualizations/dashboards/build-dashboards/view-dashboard-json-model/) and [manage version history](https://grafana.com/docs/grafana/latest/visualizations/dashboards/build-dashboards/manage-version-history/): dashboards are represented as JSON objects; saved versions are kept (Concepts).
- [Prometheus: metric and label naming](https://prometheus.io/docs/practices/naming/): no units hard coded, use base units (Concepts).
- [Grafana: Prometheus template variables](https://grafana.com/docs/grafana/latest/datasources/prometheus/template-variables/) and [Prometheus query editor](https://grafana.com/docs/grafana/latest/datasources/prometheus/query-editor/): `$__interval` from time range and panel width; `$__rate_interval` = max(`$__interval` + scrape interval, 4 × scrape interval); matching the data source scrape interval to avoid gaps (Going deeper).
- [Grafana: provisioning](https://grafana.com/docs/grafana/latest/administration/provisioning/): dashboard providers and `allowUiUpdates` (Task 2); provider options `updateIntervalSeconds`, `disableDeletion`, `foldersFromFilesStructure`, `allowUiUpdates` ("Cannot save provisioned dashboard"); the file's `version` is ignored (Going deeper).
- [Grafana: variables](https://grafana.com/docs/grafana/latest/dashboards/variables/): query variables, multi-value and All (Concepts)
- [Grafana HTTP API: dashboards](https://grafana.com/docs/grafana/latest/developers/http_api/dashboard/): create, get and delete by uid (Tasks 1 and 2)
- [Grafana HTTP API: admin](https://grafana.com/docs/grafana/latest/developers/http_api/admin/): reload provisioned dashboards (Part 3)
- [Prometheus HTTP API](https://prometheus.io/docs/prometheus/latest/querying/api/): what Grafana calls for each panel (Part 2)
