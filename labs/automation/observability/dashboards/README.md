# Dashboards as code

## Before you start

- `auto-observability-exporter`: the Border Gateway Protocol (BGP) metrics the second panel shows.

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

Everything you see on a Grafana dashboard is stored as one JavaScript Object Notation (JSON) document, the **dashboard model**. Clicking in the editor only edits that document. The parts this lab uses:

| Field | What it holds | Here |
|---|---|---|
| `uid` | a stable identifier, part of the dashboard's Uniform Resource Locator (URL) | `routers` → `/d/routers/routers` |
| `title`, `time`, `refresh` | the name, the default time range, how often panels re-query | `now-15m` to `now`, every `10s` |
| `templating.list` | **variables**, the drop-downs at the top | `router` |
| `panels` | the boxes: type, position, data source, queries, display options | a time series and a stat |
| `panels[].targets` | each panel's queries, in the data source's language | Prometheus Query Language (PromQL) |
| `panels[].fieldConfig.defaults.unit` | how to print the numbers | `bps` |
| `schemaVersion` | which version of the model, so newer Grafanas can migrate it | `39` |

### Variables

A **variable** turns one dashboard into many. `router` is a *query* variable: Grafana fills its drop-down by asking Prometheus `label_values(up{job="routers"}, router)`, which returns every value the `router` label has on that metric: `r1`, `r2`, `r3`.

A panel query then says `{router=~"$router"}`. Grafana replaces `$router` with the selection before sending the query; with **All** or several values selected it writes a regular expression (`r1|r3`), which is why the matcher is `=~`, not `=`. Add a fourth router to `prometheus.yml` and it appears in the drop-down without touching the dashboard.

### Units are a panel's job

Prometheus returns bare numbers; it doesn't know that `7429.03` is bits per second. The panel's **unit** does the formatting: `bps` prints `7.43 kb/s`, picks kilo, mega or giga by itself, and labels the axis. Get it wrong (`Bps`, bytes per second) and every graph is off by a factor of 8 while looking perfectly reasonable.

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
window then always holds at least four samples and always covers the whole step. This series'
panels use a recording rule with a fixed one-minute window instead, which is fine for the short
ranges it shows; for long ranges, a rule with a longer window or `$__rate_interval` on raw
counters is the right choice.

Panels also have a **min interval** setting; set it to the scrape interval so Grafana never asks
for a step shorter than the data can support.

</details>

### Two places a dashboard can live

A dashboard saved through the editor or the API lives in Grafana's own database (SQLite here). It has a version history but no review, no diff and no way back if the database is lost. A **provisioned** dashboard is loaded from a JSON file by a **dashboard provider**, a YAML Ain't Markup Language (YAML) file in `/etc/grafana/provisioning/dashboards/` that names a folder to read. The file is the truth: it goes in version control with the router configurations, and changes go through review like any other code. That is **dashboards as code**.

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
text: "Simulated. What a browser opening /d/routers/routers would make Grafana do."
tables:
  "monitor: router variable":
    columns: [value]
    rows: []
  "monitor: panel 1 lines":
    columns: [legend, bps]
    rows: []
simulate:
  - caption: "Grafana reads the dashboard JSON from its database (version 1)."
  - caption: "It fills the router drop-down: label_values(up{job=\"routers\"}, router) asks Prometheus which router values exist."
    tables: {"monitor: router variable": {set: [[r1], [r2], [r3]]}}
  - caption: "With All selected, $router becomes r1|r2|r3 and panel 1's query returns one line per router interface."
    tables: {"monitor: panel 1 lines": {set: [["r1 eth1", "1.1 kb/s"], ["r1 eth2", "1.1 kb/s"], ["r1 eth3", "18.9 kb/s"], ["r2 eth1", "…"], ["r2 eth2", "…"], ["r3 eth1", "…"], ["r3 eth2", "…"]]}}
  - caption: "Every 10 s (refresh) it asks again. The numbers it shows were scraped across the lab's links seconds earlier."
    send:
      - {path: [monitor, r1, r3], label: "GET /metrics", color: "#1c7ed6"}
      - {path: [r3, r1, monitor], label: "tx_bytes", color: "#2b8a3e", at: 1.4}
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
text: "Simulated. Prometheus returns bare numbers; the panel's unit formats them in the browser."
tables:
  "panel 1, r1 eth3":
    columns: [stage, value]
    rows:
      - [Prometheus answer, "18852.90"]
simulate:
  - caption: "Grafana's /api/ds/query hands back a data frame: a time and the number 18852.90. No unit anywhere."
  - caption: "The panel's fieldConfig says unit bps, so the browser prints 18.9 kb/s and picks kilo, mega or giga by itself."
    tables: {"panel 1, r1 eth3": {set: [[displayed (bps), "18.9 kb/s"]]}}
  - caption: "Had the unit been Bps (bytes per second), the same number would read 18.9 kB/s: a factor of 8 off, and nothing would look wrong."
    tables: {"panel 1, r1 eth3": {set: [[displayed (Bps), "18.9 kB/s"]]}}
```

### What happened

Grafana translated the panel's query into a Prometheus call, and returned **data frames**: columns of times and values, with the series name built from the `legendFormat` (`{{router}} {{device}}` became `r1 eth3`). The unit is `null` because units live in the panel, not the data: the browser applies `bps` when it draws, turning `18852.90` into `18.9 kb/s`. `eth3`, the egress interface towards `monitor`, is again the busiest: it carries the scrapes.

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
pkill -x grafana; sleep 2
grafana server --homepath /usr/share/grafana --config /etc/grafana/grafana.ini >/var/log/grafana/stdout.log 2>&1 &
for i in $(seq 60); do gapi /api/health | grep -q '"database": "ok"' && break; sleep 1; done
sleep 3
gapi /api/dashboards/uid/routers | jq -c '.meta | {provisioned, provisionedExternalId, version}'
```

```text
{"id":1,"message":"Dashboard Routers deleted","title":"Routers"}
{"provisioned":true,"provisionedExternalId":"routers.json","version":1}
```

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

The same `uid` came back, now with `provisioned: true` and the file it came from. Grafana refused the API save: with `allowUiUpdates: false` the file is the only way to change it, so the dashboard can't drift from what is in version control. Editing the file and calling the reload API picked the change up without a restart. In the browser the dashboard now says it is provisioned, and **Save** offers only to copy the JSON. A new *provider*, though, is read only at start-up, which is why the task restarted Grafana. In a real team the file goes through review like a router configuration, and a pipeline copies it to every Grafana server.

```show
title: Dashboards as code, one change
text: "Simulated. The file is the source; Grafana reloads it."
tables:
  "monitor: routers dashboard":
    columns: [where, title, version]
    rows:
      - [file, Routers, "-"]
      - [Grafana, Routers, 1]
simulate:
  - caption: "Someone edits routers.json and the change is reviewed and merged."
    tables: {"monitor: routers dashboard": {set: [[file, "Routers (from file)", "-"]]}}
  - caption: "The reload call makes the provider read the folder again; Grafana updates its copy."
    tables: {"monitor: routers dashboard": {set: [[Grafana, "Routers (from file)", 2]]}}
  - caption: "A save through the API or the editor is refused: the file stays the only truth."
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

## Verify

```console
labctl check auto-observability-dashboards
```

## Further consideration

1. A provisioned dashboard can't be saved from the editor. How would a team still let engineers experiment in the browser and get their changes into the file?
2. The `router` variable reads `up{job="routers"}`. What happens to the drop-down while a router is down for an hour, and would `label_values(router)` over all metrics behave better?
3. Your dashboard has two panels. Which panels would an on-call engineer want first on a network of 500 routers, and which would you leave off so the page stays fast?

## Reference

- [Grafana: dashboard JSON model](https://grafana.com/docs/grafana/latest/dashboards/build-dashboards/view-dashboard-json-model/): fields of the model (Concepts, Task 1)
- [Grafana: Prometheus template variables](https://grafana.com/docs/grafana/latest/datasources/prometheus/template-variables/): `$__interval` from time range and panel width; `$__rate_interval` = max(`$__interval` + scrape interval, 4 × scrape interval) (Going deeper).
- [Grafana: provisioning](https://grafana.com/docs/grafana/latest/administration/provisioning/): dashboard providers and `allowUiUpdates` (Task 2); provider options `updateIntervalSeconds`, `disableDeletion`, `foldersFromFilesStructure`, `allowUiUpdates` ("Cannot save provisioned dashboard"); the file's `version` is ignored (Going deeper).
- [Grafana: variables](https://grafana.com/docs/grafana/latest/dashboards/variables/): query variables, multi-value and All (Concepts)
- [Grafana HTTP API: dashboards](https://grafana.com/docs/grafana/latest/developers/http_api/dashboard/): create, get and delete by uid (Tasks 1 and 2)
- [Grafana HTTP API: admin](https://grafana.com/docs/grafana/latest/developers/http_api/admin/): reload provisioned dashboards (Part 3)
- [Prometheus HTTP API](https://prometheus.io/docs/prometheus/latest/querying/api/): what Grafana calls for each panel (Part 2)
