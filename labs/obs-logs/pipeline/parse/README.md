# Fields from lines, labels that stay few, and how long to keep them

## Introduction

**What this lab does, and the problem.** A router's log line is a sentence written for a person: the Border Gateway Protocol (BGP) peer and the session's new state sit somewhere in its text. To count which sessions went down, and how often, a program has to cut those values out of the sentence. Where you cut them, when the lines arrive or when you ask, decides what Loki has to index; and how long you keep each kind of line decides what its storage costs. This lab makes all three choices on the same lines.

**Where the problem came from.** Loki's makers started from a small need, which they called "select + grep" ([Veeramachaneni, 2018](https://grafana.com/blog/2018/12/12/loki-prometheus-inspired-open-source-logging-for-cloud-natives/)); `syslog-primer` tells the rest of Loki's story. Pulling fields out of a sentence is an old chore, and syslog's inventor has owned up to it: `syslog-reading-formats` tells what Eric Allman would change, and the structured data that Request for Comments (RFC) 5424 added so that a program need not scrape the text.

**Where this lab fits.** This is the third of four labs in the `syslog-pipeline` series of the module *Logs from a network*. It starts from the labels that `syslog-pipeline-collect` gave every line and the path that `syslog-pipeline-transport` tested; the next lab, `syslog-pipeline-metrics`, counts these lines into a metric and an alert.

## Before you start

<!-- only: srl -->
- `syslog-pipeline-collect`: Loki's streams and labels (`host`, `app`, `severity`, `facility`), and LogQL's stream selectors and line filters. This step goes on from there.
<!-- /only -->
<!-- only: frr -->
**This is the FRR version of `syslog-pipeline-parse`.** All four routers here run FRRouting (FRR), so their Border Gateway Protocol (BGP) lines share one shape and one parser cuts them all. What an FRR-only learner doesn't see here: a second vendor's words for the same event (SR Linux's BGP manager writes the peer and the state in another order, with no reason), which needs its own expression before the two can be counted together. The SR Linux version, `syslog-pipeline-parse`, parses both. The numbers below are from this version's own measured run.

- `syslog-pipeline-collect-frr`: Loki's streams and labels (`host`, `app`, `severity`, `facility`), and LogQL's stream selectors and line filters. This step goes on from there.
<!-- /only -->
- `syslog-primer`: why a label must have few values. This step shows what happens when it doesn't.
- Regular expressions: character classes, repetition and groups in parentheses. The step explains the named groups it adds.

## Scenario

<!-- only: srl -->
Every router's lines are in Loki, labeled by host, program, severity and facility. Now the questions get sharper. Which Border Gateway Protocol (BGP) sessions went down in the last hour, and how many times each? FRRouting (FRR) and Nokia's SR Linux describe the same event in different words, so a line filter alone can find the lines but can't count them by peer. And FRR's `bgp_update_receive` lines, a few with every session change, take up room for a month like everything else, though nobody reads them after a day.
<!-- /only -->
<!-- only: frr -->
Every router's lines are in Loki, labeled by host, program, severity and facility. Now the questions get sharper. Which Border Gateway Protocol (BGP) sessions went down in the last hour, and how many times each? A line filter alone can find the lines but can't count them by peer. And FRR's `bgp_update_receive` lines, a few with every session change, take up room for a month like everything else, though nobody reads them after a day.
<!-- /only -->

You'll pull fields out of the lines when you ask, add one small label when the lines arrive, and give the noisy lines a shorter life.

| Node | Role in this step |
|---|---|
| r2 | its session to `r1` goes down and up; then all its sessions restart |
| logs | Loki and Grafana Alloy: queries, an Alloy processing stage, Loki's retention |

## Concepts for this lab

**What a label is for.** Many logging tools index the full contents of every line. Loki, which Grafana describes as inspired by the metrics store Prometheus, indexes only the labels, and stores the raw lines compressed in **chunks**, groups of lines stored together ([Loki, Overview](https://grafana.com/docs/loki/latest/get-started/overview/)). Each different set of label values is a **stream**, and Loki keeps an index entry and separate chunks for every stream.

So a label must take only a few values: `severity` has eight, `host` one per device. Grafana's guidance for Loki is to keep labels **bounded**: a small, known set of values, used to pick which streams to read.

**Cardinality** is how many different values something takes. Putting a high-cardinality value like a peer address, a user name, or a request number into a label creates a new stream for almost every line, which builds a huge index and flushes thousands of tiny chunks. Those values stay in the line, and you pull them out when you ask.

| Value | Label or line? | Why |
|---|---|---|
| router name (`host`) | label | one per device, and nearly every question starts with it |
<!-- only: srl -->
| program (`app`) | label | a handful: `bgpd`, `zebra`, `sr_bgp_mgr` |
<!-- /only -->
<!-- only: frr -->
| program (`app`) | label | a handful: `bgpd`, `zebra`, `mgmtd`, `staticd`, and the tags of test lines such as `udp-test` |
<!-- /only -->
| severity, facility | label | eight severities, a few facilities |
| kind of line (session change or update) | label, if you need it | two or three fixed values, used to pick streams (Part 2) |
| BGP peer address | line | one per peer, and peers come and go |
| state (Up, Down) | line, extracted when asked | only needed inside the BGP lines you've already picked |

**Parsing at query time.** Keeping fields inside the line buys flexibility: you do not have to predict every question before logs arrive, and you can extract a new field from last month's logs without re-indexing anything. The trade-off is work at query time, because Loki fetches, decompresses and scans the selected streams' chunks.

After the selector and the line filters, a LogQL query can **parse** each line it kept and give it extracted labels, which exist only for that query. Pick the lightest parser that fits the line's shape:

| Parser | What it does | Example |
|---|---|---|
| `pattern` | matches the line against a pattern with named captures `<name>`, and `<_>` for parts to skip | `pattern "<_> %ADJCHANGE: neighbor <peer>(<_>) in vrf <_> <state>"` |
<!-- only: srl -->
| `regexp` | a regular expression with named groups `(?P<name>...)` | `regexp "Peer (?P<peer>[0-9.]+) moved"` |
<!-- /only -->
<!-- only: frr -->
| `regexp` | a regular expression with named groups `(?P<name>...)` | `regexp "neighbor (?P<peer>[0-9.]+)"` |
<!-- /only -->
| `logfmt`, `json` | lines that are already `key=value` pairs or JavaScript Object Notation (JSON) | not these lines |

After a parser, a **label filter** such as `| state="Down"` keeps only lines whose extracted value matches, and `line_format "{{.peer}} {{.state}}"` rewrites what each line shows. A **metric query** wraps the whole thing: `count_over_time({...} | ... [10m])` counts the lines in each 10-minute window, and `sum by (state) (...)` adds them up per extracted value.

**Retention.** Loki keeps lines until something deletes them. Its **compactor** merges the index files and, with `retention_enabled: true`, deletes chunks older than their **retention period**. That period comes from `retention_period` in `limits_config` for everything, and `retention_stream` entries, each a stream selector with its own period, for the streams that should live shorter or longer.

Deletion isn't instant: the compactor runs every `compaction_interval`, and marks chunks for deletion first, deleting them `retention_delete_delay` later (2 hours here); Loki's documentation says the delay leaves a short window to cancel chunk deletion after a configuration mistake ([Loki, Retention](https://grafana.com/docs/loki/latest/operations/storage/retention/)).

## Part 1 — Fields at query time

<!-- only: srl -->
Each FRR session change has the same shape: the unique ID, `%ADJCHANGE:`, `neighbor`, the address, the peer's announced name in brackets, `in vrf`, the virtual routing and forwarding instance (VRF), the new state, and for a Down, the reason. SR Linux writes `Peer <address> moved ... state <STATE>`. Both can be cut into fields.
<!-- /only -->
<!-- only: frr -->
Each FRR session change has the same shape: the unique ID, `%ADJCHANGE:`, `neighbor`, the address, the peer's announced name in brackets, `in vrf`, the virtual routing and forwarding instance (VRF), the new state, and for a Down, the reason. All four routers run FRR, so every one of them writes it this way, and one parser cuts them all into fields.
<!-- /only -->

```show
title: r2's session to r1 going down and up
text: "During Task 1: r2 shuts its session to r1. A BGP NOTIFICATION goes to r1, the session closes, and a few seconds later it's opened again."
live:
  link: r2:eth1
  filter: tcp port 179
  match: NOTIFICATION
  label: NOTIFICATION
  color: "#e8590c"
simulate:
  - caption: "r2 shuts its session to r1: it sends r1 a NOTIFICATION, the BGP message that closes a session, and closes it."
    send: [{from: r2, to: r1, label: NOTIFICATION, color: "#c92a2a"}]
    ports: {r2:eth1: {text: BGP down, tone: bad}}
  - caption: "Both routers log a %ADJCHANGE line for the Down, and the lines travel as before: to the relay, then to logs."
    send:
      - {path: [r1, relay, logs], label: "%ADJCHANGE Down", color: "#e8590c"}
      - {path: [r2, relay, logs], label: "%ADJCHANGE Down", color: "#e8590c", at: 0.5}
  - caption: "A few seconds later r2 opens the session again, and both log the Up. This Part turns those lines into fields, at query time."
    send:
      - {from: r2, to: r1, label: OPEN, color: "#1c7ed6"}
      - {path: [r2, relay, logs], label: "%ADJCHANGE Up", color: "#2b8a3e", at: 1.2}
    ports: {r2:eth1: null}
```

**Task 1.** On `r2`, take its session to `r1` down, wait about five seconds, and bring it back:

```text on:r2
configure terminal
router bgp 65002
neighbor 10.0.12.0 shutdown
```

```text on:r2
no neighbor 10.0.12.0 shutdown
end
```

Now ask Loki on `logs`. First the lines, with a `pattern` parser:

```bash on:logs
lq '{app="bgpd"} |= "ADJCHANGE" | pattern "<_> %ADJCHANGE: neighbor <peer>(<peer_name>) in vrf <vrf> <state>"' --since=10m --limit=6
```

Each answer line now shows the labels that differ between lines, the extracted ones among them. Two from this lab's measured run, the newest first:

<!-- only: srl -->
```text
2026-12-24T01:40:59Z {host="r2", peer="10.0.12.0", peer_name="r1", state="Up"}  [N9HHH-F8H1M] %ADJCHANGE: neighbor 10.0.12.0(r1) in vrf default Up
2026-12-24T01:40:57Z {host="r1", peer="10.0.12.1", peer_name="r2", state="Down BGP Notification received"}  [PXVXG-TFNNT] %ADJCHANGE: …
```
<!-- /only -->
<!-- only: frr -->
```text
2026-12-25T23:12:23Z {host="r2", peer="10.0.12.0", peer_name="r1", state="Up"}                             [N9HHH-F8H1M] %ADJCHANGE: neighbor 10.0.12.0(r1) in vrf default Up
2026-12-25T23:12:17Z {host="r1", peer="10.0.12.1", peer_name="r2", state="Down BGP Notification received"} [PXVXG-TFNNT] %ADJCHANGE: …
```
<!-- /only -->

The last capture, `<state>`, takes everything to the end of the line, the reason included. To get the state word alone, use `regexp`, whose groups say exactly what they match:

```bash on:logs
lq '{app="bgpd"} | regexp "neighbor (?P<peer>[0-9.]+)\\((?P<peer_name>[^)]*)\\) in vrf (?P<vrf>\\S+) (?P<state>Up|Down)" | state="Down" | line_format "{{.peer}} ({{.peer_name}}) {{.state}}"' --since=10m
```

| Part | Meaning |
|---|---|
| `{app="bgpd"}` | FRR's BGP streams only, from the index |
| `regexp "...(?P<state>Up\|Down)"` | named groups for the peer, its name, the VRF and the state word |
| `\| state="Down"` | keep only lines whose extracted state is `Down` |
| `\| line_format "{{.peer}} ({{.peer_name}}) {{.state}}"` | show just those fields |

<!-- only: srl -->
The backslashes are doubled because the regular expression sits inside a LogQL string, which sits inside the shell's single quotes. In the measured run it printed `10.0.12.1 (r2) Down` and `10.0.12.0 (r1) Down` for each time the r1–r2 session went down, once from each end, and the same for r2–r3 after the `clear bgp *` of the earlier steps. SR Linux's lines take their own expression:

```bash on:logs
lq '{app="sr_bgp_mgr"} | regexp "Peer (?P<peer>[0-9.]+) moved (?:from higher state (?P<from>[A-Z]+) to lower state |into the )(?P<to>[A-Z]+)" | line_format "{{.peer}} {{.from}} -> {{.to}}"' --since=1h
```

A line that comes back into the ESTABLISHED state prints with nothing before the arrow, `10.0.34.0  -> ESTABLISHED`: the optional group for `from` didn't take part.
<!-- /only -->
<!-- only: frr -->
The backslashes are doubled because the regular expression sits inside a LogQL string, which sits inside the shell's single quotes. In the measured run it printed `10.0.12.1 (r2) Down` and `10.0.12.0 (r1) Down`: the one time the r1–r2 session went down in the last 10 minutes, once from each end. The earlier steps' resets were older than `--since=10m`.
<!-- /only -->

Then count. How many times did each FRR session go up and down in the last hour?

```bash on:logs
logcli --addr=http://127.0.0.1:3100 --quiet instant-query 'sum by (host, peer, state) (count_over_time({app="bgpd"} |= "ADJCHANGE" | regexp "neighbor (?P<peer>[0-9.]+)\\(.*\\) in vrf \\S+ (?P<state>Up|Down)" [1h]))'
```

<!-- only: srl -->
The answer is one series for each host, peer and state, with its count: in the measured run, `{host="r1", peer="10.0.12.1", state="Down"}` was 4, and Up 4. The line filter `|= "ADJCHANGE"` matters here. Without it, the count includes every other `bgpd` line too, which the parser didn't match: they get no `peer` or `state`, and add up to one more series per host with no peer at all.
<!-- /only -->
<!-- only: frr -->
The answer is one series for each host, peer and state, with its count: in the measured run, `{host="r1", peer="10.0.12.1", state="Down"}` was 6, and Up 6; `r4`'s session to `r3`, `{host="r4", peer="10.0.34.0"}`, 5 each. The line filter `|= "ADJCHANGE"` matters here. Without it, the count includes every other `bgpd` line too, which the parser didn't match: they get no `peer` or `state`, and add up to one more series per host with no peer at all.
<!-- /only -->

The peer is a label in the answer, but not in Loki's index: it was made by the parser, for this query only.

**What happened.** `neighbor 10.0.12.0 shutdown` made `r2` send a NOTIFICATION, the BGP message that closes a session, and close the session; both routers logged it. The selector picked the `bgpd` streams from the index, the line filter and the parser read only those lines, and the label filter and `line_format` worked on what the parser found. Nothing about Loki's storage changed: the next query can cut the same lines a different way.

```quiz
question: "A colleague wants to make the peer address a Loki label, to make 'every line about 10.0.12.0' faster. What's the cost?"
choices:
  - text: "A new stream for every peer of every router, each with its own index entry and chunks, growing as peers come and go"
    correct: true
    why: "Every new label value makes a new stream. Peers are many and change, so the stream count grows with them; Grafana's guidance is to keep labels bounded and filter or parse for values like this."
  - text: "Nothing: Loki indexes the whole line anyway"
    why: "Loki indexes only the labels. That's what keeps it small, and why a label with many values costs so much."
  - text: "The address would be lost from the line"
    why: "A label is added beside the line; the text stays as it was. The cost is the number of streams."
```

## Part 2 — One small label at ingestion

Some questions come up so often that picking the right streams from the index, before reading any line, is worth a label. "Session changes only, not updates" is one: FRR logs a few `bgp_update_receive` lines with every session change, at the same severity, in the same stream.

Adding a label `kind` with only two fixed values (`session` and `update`) is a deliberate trade-off: because it is strictly bounded, it at most doubles the BGP streams, yet it buys two major wins. Queries for session changes skip update lines using the index alone, and Part 3 can give noisy update lines a 24-hour retention period while keeping session changes for a month.

**Where a label can be added.** Loki's makers wanted the labels on a log line to match the labels on the metrics from the same place: Promtail, the shipper that Alloy has since replaced, took the same relabeling configuration as Prometheus, and they wrote that the shared configuration is how they made sure the two match ([Veeramachaneni, 2018](https://grafana.com/blog/2018/12/12/loki-prometheus-inspired-open-source-logging-for-cloud-natives/)).

Alloy keeps that relabeling in a component of its own, `loki.relabel`: on `logs` its rules are the ones that turned the header's fields into `host`, `app`, `severity` and `facility`. Relabeling sees only a line's labels, never its text ([`loki.relabel`](https://grafana.com/docs/alloy/latest/reference/components/loki/loki.relabel/)). For a label decided by what a line says, Alloy has a second kind of component, `loki.process`. It runs each line through its `stage` blocks, in the order they're written ([`loki.process`](https://grafana.com/docs/alloy/latest/reference/components/loki/loki.process/)):

| Block | What it does |
|---|---|
| `stage.match` | applies the stages inside it only to the lines its **selector** picks. The selector is a LogQL stream selector, and it may add line filters |
| `stage.static_labels` | adds a label with a fixed value |

The new component has to sit in the pipeline. On `logs` the syslog listener sends straight to `loki.write` today; after Task 2 it sends to `loki.process "kind"`, which sends on to `loki.write`.

<!-- only: srl -->
```show
title: "Alloy's stages, line by line"
text: "Three of r2's lines after Task 2, and the label each one leaves with."
simplifies: "Three lines from this lab's trial; loki.process checks every stage.match in turn, as here."
scene: {type: table, from: "syslog-pipeline-parse, Task 2: Alloy 1.22 on logs"}
tables:
  "lines from r2":
    columns: [line, matches, kind]
    rows:
      - ["%ADJCHANGE: … Down", "2nd stage", "session"]
      - ["bgp_update_receive: …", "1st stage", "update"]
      - ["zebra: something else", "neither", "(none)"]
simulate:
  - caption: "An ADJCHANGE line from bgpd matches the second stage.match's filter, %ADJCHANGE|%NOTIFICATION, and leaves with kind=session."
    mark: {"lines from r2": {"%ADJCHANGE: … Down": {kind: ok}}}
  - caption: "A bgp_update_receive line matches the first stage.match and leaves with kind=update."
    mark: {"lines from r2": {"bgp_update_receive: …": {kind: info}}}
  - caption: "A line from another program matches neither selector, which both need app=bgpd: it keeps its labels and gets no kind."
    mark: {"lines from r2": {"zebra: something else": {kind: warn}}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: "Alloy's stages, line by line"
text: "Three of r2's lines after Task 2, and the label each one leaves with."
simplifies: "Three lines from this lab's trial; loki.process checks every stage.match in turn, as here."
scene: {type: table, from: "syslog-pipeline-parse-frr, Task 2: Alloy 1.22 on logs"}
tables:
  "lines from r2":
    columns: [line, matches, kind]
    rows:
      - ["%ADJCHANGE: … Down", "2nd stage", "session"]
      - ["bgp_update_receive: …", "1st stage", "update"]
      - ["zebra: something else", "neither", "(none)"]
simulate:
  - caption: "An ADJCHANGE line from bgpd matches the second stage.match's filter, %ADJCHANGE|%NOTIFICATION, and leaves with kind=session."
    mark: {"lines from r2": {"%ADJCHANGE: … Down": {kind: ok}}}
  - caption: "A bgp_update_receive line matches the first stage.match and leaves with kind=update."
    mark: {"lines from r2": {"bgp_update_receive: …": {kind: info}}}
  - caption: "A line from another program matches neither selector, which both need app=bgpd: it keeps its labels and gets no kind."
    mark: {"lines from r2": {"zebra: something else": {kind: warn}}}
```
<!-- /only -->

**Task 2.** On `logs`, put a `loki.process` component between the syslog listener and `loki.write`, then restart Alloy. The `sed` rewires the listener: its `forward_to` now names the new component's receiver. The `cat` adds the component at the end of the file, sending on to `loki.write`:

```bash on:logs
sed -i 's/^  forward_to    = \[loki.write.local_loki.receiver\]$/  forward_to    = [loki.process.kind.receiver]/' /etc/alloy/config.alloy
cat >> /etc/alloy/config.alloy <<'ALLOY'

// 4. kind: a label with two fixed values, decided by what a BGP line says
loki.process "kind" {
  stage.match {
    selector = "{app=\"bgpd\"} |= \"bgp_update_receive\""
    stage.static_labels {
      values = { kind = "update" }
    }
  }
  stage.match {
    selector = "{app=\"bgpd\"} |~ \"%ADJCHANGE|%NOTIFICATION\""
    stage.static_labels {
      values = { kind = "session" }
    }
  }
  forward_to = [loki.write.local_loki.receiver]
}
ALLOY
svc restart alloy
```

Read the wiring back:

```bash on:logs
grep -n forward_to /etc/alloy/config.alloy
```

```text
3:// Alloy runs components wired into a pipeline: each one's forward_to names the receiver of the next.
19:  forward_to    = [loki.process.kind.receiver]
25:  forward_to = []                          // only its rules are used, by the listener above
65:  forward_to = [loki.write.local_loki.receiver]
```

Line 3 is a comment. The listener (line 19) sends to `loki.process.kind`, the relabel rules send nowhere (the listener only borrows them), and `loki.process.kind` sends to `loki.write`. Both steps are needed. In Alloy a line reaches a component only if another one forwards to it, so the `loki.process` block alone would run with nothing passing through it. The selectors are LogQL strings inside an Alloy string, which is why their own double quotes have backslashes in front.

`svc restart alloy` stops Alloy and starts it again with its configuration. Alloy reads the whole file first and refuses to start on a mistake in it: if `svc` says Alloy did not start, `tail /var/log/alloy.log` shows the line and column it couldn't use, such as `component "loki.process.kinds.receiver" does not exist or is out of scope` for a misspelled name.

New labels apply to lines that arrive from now on, so make `r2` log both kinds: `clear bgp *` on `r2`. Then list the streams that have a `kind`:

```bash on:logs
logcli --addr=http://127.0.0.1:3100 --quiet series --since=10m '{kind=~".+"}'
```

```text
{app="bgpd", facility="local7", host="r2", job="syslog", kind="update", service_name="bgpd", severity="informational"}
{app="bgpd", facility="local7", host="r2", job="syslog", kind="session", service_name="bgpd", severity="informational"}
```

(along with the same for `r1` and `r3`, whose sessions to `r2` restarted too: six streams with a `kind` in the measured run). `{kind="session"}` now picks session changes from the index alone.

**What happened.** Each line from rsyslog came into Alloy's syslog listener, got its `host`, `app`, `severity` and `facility` labels from the relabel rules, then went to `loki.process "kind"` and through its two `stage.match` blocks. A line that matched a selector left with a `kind`; a line that matched neither left as before. Because `kind` changes the label set, FRR's lines that used to share one stream per router now go into two.

```quiz
question: "Why does each match selector start with {app=\"bgpd\"}, when the line filter alone would find the right lines?"
choices:
  - text: "So only FRR's BGP lines are tested: another program's line containing the same words won't get a kind"
    correct: true
    why: "The label selector narrows which lines each stage looks at, so the kind label means what it says: a line from bgpd about a session or an update."
  - text: "Alloy requires a label selector before a line filter"
    why: "The selector is a LogQL stream selector, which does need at least one label matcher, but the reason to pick app=\"bgpd\" is what the label should mean."
  - text: "It makes Loki index the line"
    why: "Nothing here makes Loki index the line. Only the labels are indexed."
```

## Part 3 — How long to keep lines

Right now Loki keeps everything forever. Its storage grows until the disk fills. Retention puts a limit on it, per stream if you like.

<!-- only: srl -->
```show
title: "Which period each stream gets"
text: "Step through the compactor's choice for three of logs' streams after Task 3."
simplifies: "Three streams of this lab; Loki's rule order is from its retention documentation."
scene: {type: table, from: "syslog-pipeline-parse, Task 3: Loki 3.7 limits_config on logs"}
tables:
  "streams in Loki":
    columns: [stream, matches, kept]
    rows:
      - ["{host=\"r2\", kind=\"update\"}", "retention_stream", "24h"]
      - ["{host=\"r2\", kind=\"session\"}", "nothing", "744h"]
      - ["{host=\"srl1\", app=\"sr_bgp_mgr\"}", "nothing", "744h"]
simulate:
  - caption: "A retention_stream selector that matches comes first: r2's update lines match {kind=\"update\"} and are kept a day."
    mark: {"streams in Loki": {"{host=\"r2\", kind=\"update\"}": {kept: warn}}}
  - caption: "No selector matches the session lines, so the global retention_period applies: 744 hours."
    mark: {"streams in Loki": {"{host=\"r2\", kind=\"session\"}": {kept: ok}}}
  - caption: "srl1's lines never got a kind label, so they keep the global period too. Retention sees only labels."
    mark: {"streams in Loki": {"{host=\"srl1\", app=\"sr_bgp_mgr\"}": {kept: ok}}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: "Which period each stream gets"
text: "Step through the compactor's choice for three of logs' streams after Task 3."
simplifies: "Three streams of this lab; Loki's rule order is from its retention documentation."
scene: {type: table, from: "syslog-pipeline-parse-frr, Task 3: Loki 3.7 limits_config on logs"}
tables:
  "streams in Loki":
    columns: [stream, matches, kept]
    rows:
      - ["{host=\"r2\", kind=\"update\"}", "retention_stream", "24h"]
      - ["{host=\"r2\", kind=\"session\"}", "nothing", "744h"]
      - ["{host=\"r1\", app=\"zebra\"}", "nothing", "744h"]
simulate:
  - caption: "A retention_stream selector that matches comes first: r2's update lines match {kind=\"update\"} and are kept a day."
    mark: {"streams in Loki": {"{host=\"r2\", kind=\"update\"}": {kept: warn}}}
  - caption: "No selector matches the session lines, so the global retention_period applies: 744 hours."
    mark: {"streams in Loki": {"{host=\"r2\", kind=\"session\"}": {kept: ok}}}
  - caption: "r1's zebra lines, like every program's but bgpd's, never get a kind label, so they keep the global period too. Retention sees only labels."
    mark: {"streams in Loki": {"{host=\"r1\", app=\"zebra\"}": {kept: ok}}}
```
<!-- /only -->

**Task 3.** On `logs`, add a default retention of 31 days (744 hours), a shorter one for the update lines, and a compactor that applies them. In `/etc/loki/loki.yaml`, `limits_config` gets:

```yaml
  retention_period: 744h
  retention_stream:
    - selector: '{kind="update"}'
      priority: 1
      period: 24h
```

and a new section at the end:

```yaml
compactor:
  working_directory: /var/lib/loki/compactor
  compaction_interval: 10m
  retention_enabled: true
  delete_request_store: filesystem
  retention_delete_delay: 2h
```

Both in one go, then a restart:

```bash on:logs
sed -i 's/^  split_queries_by_interval: 24h$/  split_queries_by_interval: 24h\n  retention_period: 744h\n  retention_stream:\n    - selector: '"'"'{kind="update"}'"'"'\n      priority: 1\n      period: 24h/' /etc/loki/loki.yaml
cat >> /etc/loki/loki.yaml <<'YML'

compactor:
  working_directory: /var/lib/loki/compactor
  compaction_interval: 10m
  retention_enabled: true
  delete_request_store: filesystem
  retention_delete_delay: 2h
YML
svc restart loki
```

| Setting | Meaning |
|---|---|
| `retention_period: 744h` | delete lines older than 31 days |
| `retention_stream` | per-selector periods; `{kind="update"}` keeps 24 hours, the shortest period Loki allows. `priority` decides between several selectors that match one stream: the highest wins |
| `compactor: retention_enabled: true` | the compactor applies retention; without it, the periods do nothing |
| `compaction_interval: 10m` | how often the compactor runs |
| `delete_request_store: filesystem` | where the compactor keeps delete requests, the ones made through Loki's application programming interface (API) for deleting log lines. Loki 3 refuses to start with retention on and this unset (`compactor.delete-request-store should be configured when retention is enabled`) |
| `retention_delete_delay: 2h` | how long chunks stay marked before they are deleted |

Ask Loki what it's running with:

```bash on:logs
wget -qO- http://127.0.0.1:3100/config | grep -E 'retention_(enabled|period)|selector'
```

<!-- only: srl -->
```text
  enforce_retention_period: false
  retention_enabled: true
  retention_period: 31d
    selector: '{kind="update"}'
  retention_period: 0s
- retention_period
```
<!-- /only -->
<!-- only: frr -->
```text
  enforce_retention_period: false
  retention_enabled: true
  retention_period: 31d
    selector: '{kind="update"}'
  retention_period: 0s
- retention_period
```
<!-- /only -->

Loki shows 744h as `31d`. (The other three lines are settings elsewhere in Loki's configuration whose names hold the same words, left at their defaults.) Nothing is deleted yet: no line in this lab is older than a day. The compactor will mark the oldest update lines when they pass 24 hours, and delete them two hours after that.

**What happened.** Loki read the new limits and started its compactor. Every 10 minutes the compactor goes through the index, and for each chunk compares the chunk's age with the period for its stream: 24 hours if the stream's labels match `{kind="update"}`, otherwise 744 hours.

That's why the `kind` label from Part 2 mattered: retention picks streams by their labels, never by what the lines say. Without a label for the update lines, they'd share the session lines' stream and their month.

<details class="deeper"><summary>Going deeper: how the compactor handles overlapping rules and timing</summary>

When more than one retention_stream rule matches a stream, Loki picks the rule with the highest priority value (a larger number means a higher priority), not the shortest or longest period. That lets you write a broad short-retention rule (such as 24 hours for noisy updates) and override it with a higher-priority rule for particular streams. Because the compactor runs on an interval and waits out the delete delay after marking chunks, chunks can stay in storage somewhat past the configured retention period ([Loki, Retention](https://grafana.com/docs/loki/latest/operations/storage/retention/)).

</details>

```quiz
question: "You want r1's lines kept 90 days because of an audit, and everything else as now. What do you add?"
choices:
  - text: "A retention_stream entry with selector {host=\"r1\"}, period 2160h, and a priority above the update entry's"
    correct: true
    why: "Retention is per stream selector. r1's update lines match both selectors; the higher priority decides which period they get."
  - text: "A line filter |= \"r1\" in the retention selector"
    why: "Retention selectors are stream selectors over labels only. Lines can't be chosen by their text here."
  - text: "Nothing: retention_period applies per host"
    why: "retention_period is one period for everything; per-stream periods need retention_stream."
```

## Summary

- You pulled the peer and the state out of BGP lines when you asked, added one small label when lines arrive, and gave the update lines a shorter life.
- A label must take only a few values, because every new combination of labels is a new stream with its own index entry and chunks.
- A value such as a peer address stays in the line, and a parser extracts it for one query without changing anything in storage.
- Parsing when you ask means you don't have to predict the question, at the cost of reading the selected streams each time.
- Filter before you parse and count. Lines the parser doesn't match still count, without the extracted labels.
- A label with two fixed values lets a query skip the update lines from the index alone, and new labels apply only to lines that arrive from then on.
- Retention picks streams by their labels, never by their text, so lines that need different periods need different labels.
- The compactor marks old chunks first and deletes them after a delay, so a line can outlive its period a little.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Bounded label | A label with a small, known set of values | Concepts for this lab |
| Cardinality | How many different values something takes | Concepts for this lab |
| Parser | A step in a query that cuts a line into extracted labels | Concepts for this lab |
| Extracted label | A label made by a parser, which exists only for that query | Concepts for this lab |
| Label filter | Keeps only lines whose label has a given value | Concepts for this lab |
| Metric query | A query that counts lines over a time window instead of returning them | Concepts for this lab |
| Component | One block of Alloy's configuration that does one job, wired to the next by its `forward_to` | Part 2 |
| Match stage | A `stage.match` block in Alloy's `loki.process`, which applies its own stages only to the lines its selector picks | Part 2 |
| Static label | A label with a fixed value, added as the line arrives | Part 2 |
| Retention period | How long Loki keeps the lines of a stream | Part 3 |
| Compactor | The part of Loki that merges index files and deletes chunks past their period | Concepts for this lab |
| Delete delay | How long marked chunks wait before they are deleted | Concepts for this lab |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check syslog-pipeline-parse
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check syslog-pipeline-parse-frr
```
<!-- /only -->

## Security lens

- **What an attacker could do:** a sender that can make Loki create streams can make it create very many: one that logs with a new host name or program in every line makes a new stream each time, and fills the index. Over the network, anything that reaches the collector's port 514 can try.
<!-- only: srl -->
- **How you'd notice:** the number of streams per label. `logcli --addr=http://127.0.0.1:3100 series --since=1h --analyze-labels '{job="syslog"}'` lists each label with how many values it has. In the measured run, after Task 2: 18 streams; `app` 8 values, `service_name` 8 (Loki 3 copies it from `app`, so it adds no streams), `host` 4, `severity` 3, `kind` 2, `facility` 2. A `host` with thousands of values is not your network.
<!-- /only -->
<!-- only: frr -->
- **How you'd notice:** the number of streams per label. `logcli --addr=http://127.0.0.1:3100 series --since=1h --analyze-labels '{job="syslog"}'` lists each label with how many values it has. In the measured run, after Task 3: 23 streams; `app` 8 values, `service_name` 8 (Loki 3 copies it from `app`, so it adds no streams), `host` 4, `severity` 3, `kind` 2, `facility` 1 (every router logs to `local7`). A `host` with thousands of values is not your network.
<!-- /only -->
- **How you'd stop it:** label only from values you control (here, the relay's sender table names every host), keep each label's values few, and let Loki's own limits refuse what grows too fast.
- **Retention is evidence:** an investigation can only go back as far as your shortest retention for the lines it needs. Decide retention by what you'd need after an incident, not only by disk space; keep security-relevant streams longer.

## Further consideration

<!-- only: srl -->
1. A Down line names the peer by address on FRR and by address on SR Linux, but the reason only on FRR. Which question can you answer for FRR's sessions and not for SR Linux's, and where would you get the missing part?
<!-- /only -->
<!-- only: frr -->
1. FRR's Down line ends with the reason (`Admin. shutdown`, `BGP Notification received`, `User reset`). How would you count Downs by reason with a parser, and why would you still not make the reason a label?
<!-- /only -->
2. You could parse at ingestion instead: an Alloy `stage.regex` could extract the state and a `stage.labels` keep it as a label. When is that better than parsing when you ask, and when is it worse?
3. Some sites keep a month of logs in Loki and years in cheap storage elsewhere. Which of these lines would you send to long storage, and which would you let go after a day?


## Reference

- [Grafana Loki, Labels](https://grafana.com/docs/loki/latest/get-started/labels/) and [label best practices](https://grafana.com/docs/loki/latest/get-started/labels/bp-labels/): streams, bounded labels and cardinality (Concepts).
- [Grafana Loki, Log queries](https://grafana.com/docs/loki/latest/query/log_queries/): parsers (`pattern`, `regexp`, `logfmt`, `json`), label filters and `line_format` (Part 1).
- [Grafana Loki, Metric queries](https://grafana.com/docs/loki/latest/query/metric_queries/): `count_over_time` and `sum by` (Part 1).
- [Grafana Alloy, `loki.process`](https://grafana.com/docs/alloy/latest/reference/components/loki/loki.process/): stages run in order, `stage.match` and its selector, `stage.static_labels` (Part 2).
- [Grafana Alloy, `loki.relabel`](https://grafana.com/docs/alloy/latest/reference/components/loki/loki.relabel/): relabeling rewrites a line's labels (Part 2).
- [Grafana Loki, Retention](https://grafana.com/docs/loki/latest/operations/storage/retention/): the compactor, `retention_period`, `retention_stream` and priority, the delete delay and its reason, and `delete_request_store` (Part 3).
- [Grafana Loki, Upgrade notes for 3.0](https://grafana.com/docs/loki/latest/setup/upgrade/): `delete_request_store` required with retention, the compactor's `shared_store` removed, and the `service_name` label (Parts 2 and 3).
- [Grafana Loki, Overview](https://grafana.com/docs/loki/latest/get-started/overview/): Loki indexes only labels, inspired by Prometheus; compressed chunks (Concepts).
- [Goutham Veeramachaneni, "Loki: Prometheus-inspired, open source logging for cloud natives"](https://grafana.com/blog/2018/12/12/loki-prometheus-inspired-open-source-logging-for-cloud-natives/), Grafana Labs blog, December 2018: what Loki's makers needed, and why Promtail, Alloy's predecessor, relabeled as Prometheus does (Introduction, Part 2).
- [Grafana Loki, LogCLI](https://grafana.com/docs/loki/latest/query/logcli/): `query`, `instant-query` and `series` (Parts 1 and 2).
