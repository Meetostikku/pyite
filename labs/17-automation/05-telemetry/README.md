# Streaming telemetry

## Before you start

- `auto-gnmi`: gNMI over gRPC, `Capabilities`, `Get`, `Set`, and `JSON_IETF` encoding.
- `auto-reading-gnmi-telemetry`: deeper dive into `Subscribe` modes (`ONCE`, `POLL`, `STREAM`), `sync_response`, router timestamps, and cadence sizing.
- `auto-primer`: overview of polling versus streaming telemetry and subscribe modes.

## Scenario

An operations collector `collector` monitors Nokia SR Linux router `r1` (`192.168.1.1:57400`), which forwards traffic to peer `r2` over `e1-2` (`10.0.1.0/31`). Both routers run SR Linux because it includes a full Yet Another Next Generation (YANG) model and a gRPC Network Management Interface (gNMI) streaming server; Free Range Routing (FRR) does not expose a native gNMI server.

Unlike `auto-gnmi`, `r1`'s gNMI server is already enabled on `network-instance default` port `57400`. Currently, nothing is subscribing to `r1`'s counters or link state.

In this lab you replace periodic polling with gNMI `Subscribe`: streaming interface counters on a fixed cadence (`sample`), catching a brief link flap within moments (`on-change`), and combining both into a declarative YAML Ain't Markup Language (YAML) collector configuration using `target-defined` mode.

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| `collector` | telemetry collector (`gnmic`) | — | `eth1` `192.168.1.10/24` → `r1` |
| `r1` | gNMI target (SR Linux) | `system0` `10.255.0.1/32` | `e1-1` `192.168.1.1/24` → `collector`; `e1-2` `10.0.1.0/31` → `r2` |
| `r2` | peer router (SR Linux) | `system0` `10.255.0.2/32` | `e1-1` `10.0.1.1/31` → `r1` |

## Concepts for this lab

### Why polling misses events

Traditional monitoring uses **polling**: a server asks each router for its counters every 5 minutes using Simple Network Management Protocol (SNMP) or Command-Line Interface (CLI) scripts. Polling fails in two ways:

- **Invisible short faults.** A link that drops for 10 seconds between two 5-minute polls looks completely healthy at both timestamps.
- **Smoothed-out bursts.** A 20-second microburst that saturates a link gets averaged across 300 seconds, hiding packet drops.

**Streaming telemetry** inverts the model: the collector opens one persistent bidirectional gRPC Remote Procedure Call (RPC) stream over Hypertext Transfer Protocol (HTTP) version 2 and Transport Layer Security (TLS) (`Subscribe`, OpenConfig gNMI spec §3.5), and the router **pushes** updates directly from its operational state tree as events happen or timers tick. For the full protocol walkthrough, see `auto-reading-gnmi-telemetry`.

Unlike `Get` (one request, one response), `Subscribe` is defined as a bidirectional stream: the client opens one HTTP/2 stream, sends a `SubscribeRequest` carrying a `SubscriptionList` (encoding, list mode, optional path `prefix`, and one or more `Subscription` paths with intervals in nanoseconds), and then listens while the router sends an ongoing sequence of `SubscribeResponse` messages. Each response carries a `Notification` with a 64-bit nanosecond `timestamp`, updated path-value pairs, and any deleted paths — with zero per-sample request overhead.

### Subscribe modes: stream, sample, on-change, and target-defined

A gNMI `SubscribeRequest` sets two levels of mode (gNMI spec §3.5.1.5):

1. **SubscriptionList mode**:
   - **`ONCE`**: stream one complete snapshot of all requested paths, send `sync_response`, and close the stream.
   - **`POLL`**: keep the stream open and push a fresh snapshot only when the collector sends an explicit `Poll` message.
   - **`STREAM`**: keep the stream open indefinitely and push updates continuously.
2. **Stream subscription mode** (per path inside `STREAM`):
   - **`sample`**: push the value at a fixed interval (`--sample-interval 2s`), whether it changed or not. Designed for **counters** (`in-packets`, `in-octets`, `out-discarded-packets`) that increment on every packet.
   - **`on-change`**: push an initial snapshot of current state, emit a **`sync_response`** marker so the collector knows the initial snapshot is complete, and then push **only** when the value changes. Designed for **state** (`oper-state`, Border Gateway Protocol (BGP) `session-state`).
   - **`target-defined`**: let the router pick per leaf — `sample` for counters and `on-change` for state.

```mermaid
sequenceDiagram
  participant C as collector
  participant R as r1 (gNMI)
  C->>R: Subscribe (STREAM, on-change: oper-state)
  R->>C: Initial snapshot: oper-state = up
  R->>C: sync_response (snapshot complete)
  Note over R: link flaps down for 2 s
  R->>C: Update: oper-state = down
  Note over R: link recovers
  R->>C: Update: oper-state = up
```

### Router timestamps, sync_response, and cadence versus load

Every `SubscribeResponse` carries a 64-bit nanosecond **`timestamp`** stamped by the **router's** clock when it sampled the leaf — not the collector's arrival time. Rate calculations (`delta octets / delta time`) stay accurate even if the management network delays a packet.

Consider a concrete example on `ethernet-1/2`: at `t1 = 1796069702.053922958` s, `r1` samples `in-octets = 1,000,000`, and exactly two seconds later at `t2 = 1796069704.053922958` s, `r1` samples `in-octets = 1,250,000`. Using `r1`'s timestamps gives `(250,000 × 8) / 2.0 s = 1.0` megabits per second. If management-network congestion delayed the second packet by 400 milliseconds, a collector using its own arrival clock would divide by `2.4 s` and under-report throughput as `0.83` megabits per second — a 17% error from jitter alone.

Meanwhile, **`sync_response`** (gNMI spec §3.5.1.4) marks the boundary between existing state and new transitions. When a collector restarts and subscribes `on-change` to 500 interfaces, `r1` streams the current `oper-state` of every port, then emits `sync_response: true`. Only updates arriving *after* `sync_response` represent live transitions, preventing a restarted collector from paging on-call engineers about ports that were already shut down weeks ago.

Because a healthy `on-change` stream can stay completely silent for hours, gNMI also defines two optional stream controls (gNMI spec §3.5.1.5.2): **`heartbeat_interval`** forces an `on-change` path to emit periodic proof-of-life updates even when nothing changes, and **`suppress_redundant`** lets a `sample` subscription skip pushing a counter when its value has not moved since the last tick. When `gnmic` receives raw `SubscribeResponse` protobufs with `--format event`, it flattens each notification into a JavaScript Object Notation (JSON) event object: the YANG list key `[name=ethernet-1/2]` becomes a label (`tags.interface_name`), the router address becomes `tags.source`, and the leaf values sit in a `values` map ready for time-series databases.

Every sample costs Central Processing Unit (CPU) time on the router to serialize the update, bandwidth on the management Local Area Network (LAN), and storage writes on the collector. Sampling 400 leaf switches with 64 ports each (25,600 ports) every 1 second produces 25,600 snapshots per second — 10 times the load of sampling every 10 seconds. The design rule is simple: put **state** on `on-change` (zero traffic when quiet, an update as soon as the router sees something break), and choose a **`sample`** interval for counters that catches the bursts you care about without overwhelming the router or collector.

<details class="deeper"><summary>Going deeper: the Subscribe messages, field by field</summary>

The modes above are just numbers in a few Protocol Buffers messages, and knowing them explains some
surprises. Task 1's subscription, written out with the field names and numbers from `gnmi.proto`:

| Message | Field (number) | Task 1 value | Notes |
|---|---|---|---|
| `SubscribeRequest` | `subscribe` (1) | a `SubscriptionList` | the other choice, `poll` (3), is only for `POLL` mode |
| `SubscriptionList` | `mode` (5) | `STREAM` = `0` | `ONCE` = `1`, `POLL` = `2` |
| `SubscriptionList` | `subscription` (2) | one `Subscription` | repeat it for more paths in the same stream |
| `Subscription` | `path` (1) | `/interface[name=ethernet-1/2]/statistics` | a structured `Path`, as in `auto-gnmi` |
| `Subscription` | `mode` (2) | `SAMPLE` = `2` | `TARGET_DEFINED` = `0`, `ON_CHANGE` = `1` |
| `Subscription` | `sample_interval` (3) | `2000000000` | nanoseconds: `--sample-interval 2s` |
| `Subscription` | `suppress_redundant` (4), `heartbeat_interval` (5) | not set | see "Router timestamps" above |

Two values are worth knowing by heart. `STREAM` and `TARGET_DEFINED` are both `0`, the value a
Protocol Buffers field has when nobody sets it, so a client that forgets to set either mode still gets a
stream in which the router picks the mode per leaf. And a `sample_interval` of `0` doesn't mean
"never": the specification (§3.5.1.5.2) tells the router to send at the lowest interval it can,
while an interval it can't support must be rejected with `InvalidArgument`.

Every message the router sends back is a `SubscribeResponse` holding exactly one of two things:
`update` (1), a `Notification` with the 64-bit `timestamp` (1), an optional `prefix` (2), the
changed values in `update` (4) and any deleted paths in `delete` (5); or `sync_response` (3), a bare
`true`. That is why `sync_response` arrives as a message of its own rather than as a flag on the last
snapshot (§3.5.1.4). Each `Update` can also carry `duplicates` (4), the number of updates the
router coalesced because the client was too slow to keep up (§2.1). Notifications may also arrive
out of timestamp order, and the specification forbids a client to assume they won't (§3.5.1.4):
another reason to compute rates from the router's `timestamp`, sorted, rather than from arrival order.

</details>

## Part 1 — Sampled streaming telemetry

### Pushing counters on a fixed cadence

Interface counters (`in-packets`, `out-octets`, `in-discarded-packets`) change with every packet, so subscribing to them `on-change` would flood the collector. Instead, `sample` mode tells `r1` to read the counter subtree on a steady timer and push each snapshot over the open gRPC stream.

With `gnmic`'s `--format event`, each gNMI `SubscribeResponse` is transformed into flat JavaScript Object Notation (JSON) events with a nanosecond timestamp, tags (`source`, `interface_name`, `subscription-name`), and a `values` map ready for time-series databases or `jq`.

```show
title: Sampled counter stream every 2 seconds
text: "Live: gNMI stream packets on collector–r1 (TCP 57400) while Task 1 subscribes to ethernet-1/2 statistics."
live:
  link: collector:eth1
  filter: tcp port 57400
  label: "gNMI Subscribe"
  color: "#1c7ed6"
simulate:
  - caption: "collector sends one SubscribeRequest (mode: STREAM, sample: 2s) for /interface[name=ethernet-1/2]/statistics."
    send:
      - {from: collector, to: r1, label: "Subscribe sample 2s", color: "#1c7ed6"}
    ports: {r1:e1-1: {text: "stream open", tone: info}}
  - caption: "Every 2 seconds, r1 pushes a fresh counter snapshot over the same HTTP/2 stream — no new request needed."
    send:
      - {from: r1, to: collector, label: "sample #1 (t=0s)", color: "#2b8a3e"}
      - {from: r1, to: collector, label: "sample #2 (t=2s)", color: "#2b8a3e", at: 0.8}
      - {from: r1, to: collector, label: "sample #3 (t=4s)", color: "#2b8a3e", at: 1.6}
    ports: {r1:e1-1: {text: "pushing 2s", tone: ok}}
```

**Predict:** If no traffic crosses `r1–r2` during a 6-second `sample` subscription with `--sample-interval 2s`, will `r1` stay silent or still push samples every 2 seconds?

**Task 1.** On `collector`, stream `/interface[name=ethernet-1/2]/statistics` from `r1` in `sample` mode at a 2-second cadence (`--format event`) for 6 seconds, saving the JSON events to `/tmp/sample-counters.json`. Optionally run **Send 5 pings across r1–r2** from **Tests** while it runs to watch `in-packets` and `out-packets` climb.

```bash on:collector
timeout 6 gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify \
  subscribe \
  --path /interface[name=ethernet-1/2]/statistics \
  --mode stream --stream-mode sample --sample-interval 2s \
  --format event > /tmp/sample-counters.json || true
head -n 25 /tmp/sample-counters.json
```

Sample output from `/tmp/sample-counters.json`:

```text
[
  {
    "name": "default-1796069702",
    "timestamp": 1796069702053922958,
    "tags": {
      "interface_name": "ethernet-1/2",
      "source": "192.168.1.1:57400",
      "subscription-name": "default-1796069702"
    },
    "values": {
      "/interface/statistics/in-packets": "8"
    }
  },
  ...
]
```

Every field in the `gnmic` event structure maps to a telemetry pipeline concept:

| Field | Meaning |
|---|---|
| `name` / `tags.subscription-name` | Name of the subscription (`default-<epoch>` when not named explicitly in a YAML file) |
| `timestamp` | 64-bit nanosecond epoch stamped by `r1` when the counter was sampled |
| `tags.interface_name` | YANG list key (`ethernet-1/2`) extracted into a metric label for grouping |
| `tags.source` | Target router address (`192.168.1.1:57400`) |
| `values` | Map of leaf paths to values; 64-bit counters (`"8"`) are quoted strings per Request for Comments (RFC) 7951 §6.1 |

### What happened

Even with a single `SubscribeRequest`, `r1` pushed multiple counter snapshots 2 seconds apart — including when the link was idle — because `sample` mode always emits on its timer. Every event carries `r1`'s own nanosecond timestamp (`timestamp`), not the collector's arrival time, so network jitter between `r1` and `collector` does not distort rate calculations.

<details class="deeper"><summary>Going deeper: turning sampled counters into a rate, and the traps on the way</summary>

A counter is a running total since some starting point, so a single sample says nothing about load.
A collector keeps the previous sample of each counter and computes:

```text
rate (bit/s) = (in-octets now − in-octets before) × 8 / (timestamp now − timestamp before)
```

with both timestamps from the router (gNMI specification §2.1 says the timestamp is when the
device collected the value from its source). Three things break that sum in practice:

- **Resets.** A line card reboot, a process restart or a `clear` command sets the counter back to
  zero, and the difference goes negative. Collectors treat any drop as a reset: they take the new
  value as the increase since the reset. Prometheus's `rate()` does exactly that.
- **Bundled timestamps.** The specification (§3.5.2.1) lets a router put several leaves into one
  Notification with one timestamp. For counters it must not hide a precise hardware timestamp
  that way; but if two counters were really read at slightly different moments, a rate from them
  carries that error.
- **Sampling artifacts.** A router that refreshes a counter from its hardware only every few
  seconds returns the newest reading when asked. If your sample interval isn't a whole multiple of
  that refresh, some samples cover one refresh period and others two, so a constant flow shows up as
  alternating spikes and dips. Choose sample intervals that are whole multiples of the platform's
  internal refresh.

`carrier-transitions`, one of the leaves you saw in Part 3, is a counter of a different kind: it
counts events, not bytes. Its rate (transitions per minute) is a better flap detector than reading
`oper-state` at intervals.

A `sample_interval` of `0` asks the router for "as fast as you can"; one it can't meet must be
refused with `InvalidArgument` (§3.5.1.5.2), not silently slowed.

</details>

> **Think about it:** Why is computing a link's bits-per-second rate from the router's `timestamp` in each gNMI event more accurate than using the collector's local wall clock?

```quiz
question: "No traffic crosses r1–r2 during a sample subscription at 2 s. What does r1 send?"
choices:
  - text: "A sample every 2 seconds anyway, because sample mode emits on its timer"
    correct: true
    why: "Sample mode doesn't care whether values changed."
  - text: "Nothing, because the counters didn't change"
    why: "That's on-change behaviour."
  - text: "One sample, then silence"
    why: "Sampling continues for the whole subscription."
```

```quiz
question: "Why is every event stamped with r1's own nanosecond timestamp?"
choices:
  - text: "So rates computed from the samples aren't distorted by jitter on the way to the collector"
    correct: true
    why: "The sample time is when r1 read the counter, not when the collector got it."
  - text: "So the collector can sort events alphabetically"
    why: "Timestamps order events in time; accuracy of rates is the point."
  - text: "Because the collector has no clock"
    why: "It has one, but its clock measures arrival."
```

## Part 2 — On-change subscriptions

### Catching a 2-second fault that polling would miss

In real outages, links often flap for just a few seconds — long enough to drop routing adjacencies and reset Transmission Control Protocol (TCP) sessions, yet short enough to vanish between 5-minute SNMP polls. An **`on-change`** subscription solves this: `r1` sends the current state once (followed by `sync_response`), then stays silent until the leaf actually changes, at which point it pushes the new value immediately.

```show
title: On-change catches a 2-second link flap
text: "Simulated. While polling sleeps, an on-change stream receives both down and up transitions immediately."
start:
  ports:
    r1:e1-2: {text: "oper: up", tone: ok}
tables:
  "collector: /tmp/onchange-events.json":
    columns: [event, oper-state]
    rows:
      - [initial sync, up]
simulate:
  - caption: "What-if fault: ethernet-1/2 is disabled for 2 seconds. r1 immediately pushes oper-state: down."
    links: {r1:e1-2: down}
    ports: {r1:e1-2: {text: "oper: down", tone: bad}}
    send:
      - {from: r1, to: collector, label: "on-change: down", color: "#c92a2a"}
    tables:
      "collector: /tmp/onchange-events.json":
        set:
          - ["t+2s (flap)", down]
  - caption: "ethernet-1/2 is re-enabled. r1 immediately pushes oper-state: up — both transitions are captured."
    links: {r1:e1-2: up}
    ports: {r1:e1-2: {text: "oper: up", tone: ok}}
    send:
      - {from: r1, to: collector, label: "on-change: up", color: "#2b8a3e"}
    tables:
      "collector: /tmp/onchange-events.json":
        set:
          - ["t+4s (recover)", up]
```

### What if a link flaps for only two seconds?

**Predict:** Starting with `ethernet-1/2` up, you open an `on-change` subscription to `/interface[name=ethernet-1/2]/oper-state`, disable `ethernet-1/2` for 2 seconds, and re-enable it. How many events in total (including the initial sync) should `/tmp/onchange-events.json` contain?

**Task 2.** On `collector`, start an 8-second `on-change` subscription to `/interface[name=ethernet-1/2]/oper-state` writing to `/tmp/onchange-events.json`, flap `r1` `ethernet-1/2` down for 2 seconds and back up (using `gnmic set`, or by right-clicking `r1–r2` in the topology for **Take link down** / **Bring link up**), and inspect the captured events.

```bash on:collector
rm -f /tmp/onchange-events.json
timeout 8 gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify \
  subscribe \
  --path /interface[name=ethernet-1/2]/oper-state \
  --mode stream --stream-mode on-change \
  --format event > /tmp/onchange-events.json &
SUB_PID=$!
sleep 2
gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify -e json_ietf \
  set --update-path /interface[name=ethernet-1/2]/admin-state --update-value '"disable"' >/dev/null
sleep 2
gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify -e json_ietf \
  set --update-path /interface[name=ethernet-1/2]/admin-state --update-value '"enable"' >/dev/null
wait "$SUB_PID" || true
cat /tmp/onchange-events.json
```

Sample output from `/tmp/onchange-events.json` (timestamps ~2.0 s apart):

```text
[
  {
    "name": "default-1796069709",
    "timestamp": 1796069709146254709,
    "tags": { "interface_name": "ethernet-1/2", "source": "192.168.1.1:57400", ... },
    "values": { "/interface/oper-state": "up" }
  }
]
[
  {
    "name": "default-1796069709",
    "timestamp": 1796069711151687773,
    "tags": { "interface_name": "ethernet-1/2", "source": "192.168.1.1:57400", ... },
    "values": { "/interface/oper-state": "down" }
  }
]
[
  {
    "name": "default-1796069709",
    "timestamp": 1796069713202961258,
    "tags": { "interface_name": "ethernet-1/2", "source": "192.168.1.1:57400", ... },
    "values": { "/interface/oper-state": "up" }
  }
]
```

### What happened

`/tmp/onchange-events.json` contains exactly three event records: the initial snapshot (`"up"`), the transition to `"down"` two seconds later, and the recovery back to `"up"` two seconds after that, each stamped to the nanosecond by `r1`. Between transitions, zero bytes crossed the management link. A 5-minute poll would have seen `"up"` before and `"up"` after and reported 100% uptime.

<details class="deeper"><summary>Going deeper: what on-change promises, and what it doesn't</summary>

The specification's words (§3.5.1.5.2) are that, after the initial updates, values "SHOULD only be
transmitted when their value changes". Reading that carefully:

- **The timestamp is the collection time.** The Notification is stamped with when the router
  collected the value from its source (§2.1), not when it was sent. Your three events were 2.0 s apart because
  that is when `r1` saw the transitions.
- **Every value change is a candidate, not a guarantee.** If a leaf flips down and up faster than
  the router's own internal event processing, the collector may see only the last value, or
  nothing. Faults shorter than a link hold-down (debounce) timer, where a platform has one
  configured, never reach the model at all: such a timer deliberately delays reporting a link going
  up or down, trading detection speed for stability.
- **Deletes are explicit.** When a node disappears (a subinterface is removed, a BGP neighbor is
  deconfigured), the specification (§3.5.2.3) requires an explicit `delete` for its path. A
  collector that ignores deletes keeps reporting ghost interfaces.
- **`updates_only`** (§3.5.1.2). A client that sets this field gets `sync_response` first and no initial
  snapshot: useful for watching configuration changes, useless for building a current picture.

`heartbeat_interval` on an on-change subscription makes the router resend the current value
anyway at that interval. Without it, silence means either "nothing changed" or "the stream is
dead"; with it, silence longer than the heartbeat means the stream is dead.

</details>

> **Think about it:** What happens if a flapping optical transceiver bounces up and down 50 times per second while 10 collectors hold `on-change` subscriptions? How can hold-timers or damping protect the control plane?

```quiz
question: "With ethernet-1/2 up, you subscribe on change and flap it down for 2 s. How many events arrive?"
choices:
  - text: "Three: the initial up, down, and up again"
    correct: true
    why: "The snapshot plus one event per change; nothing in between."
  - text: "Two: down and up"
    why: "The subscription starts with a snapshot of the current value."
  - text: "Four, one every 2 seconds"
    why: "That's sample mode at 2 s; on-change sends only on changes."
```

```quiz
question: "What would a 5-minute SNMP poll have reported for this flap?"
choices:
  - text: "Up before and up after, 100% uptime"
    correct: true
    why: "The outage fell between two polls and was never seen."
  - text: "Down for five minutes"
    why: "The poll only sees the instant it asks, and both instants were up."
  - text: "A 2-second outage"
    why: "Polling can't see anything between polls."
```

## Part 3 — Declarative collector with target-defined mode

### Mixing counters and state in one collector pipeline

`gnmic` CLI flags apply one `--stream-mode` to every path on the command line. Production collectors instead use a declarative YAML configuration file that binds multiple subscriptions — each with its own mode and cadence — to one or more targets and routes the stream to an output (a file, Prometheus, Kafka, or InfluxDB).

In **`target-defined`** mode (gNMI spec §3.5.1.5.2), the collector lets the router choose the right stream mode for each leaf: SR Linux automatically serves state leaves like `oper-state` `on-change` and counter leaves on a sample interval.

```mermaid
flowchart LR
  CFG["/etc/gnmic/telemetry.yaml"] --> G["gnmic collector"]
  G -->|"if-counters (sample 3s)<br/>if-state (target-defined)"| R1["r1 :57400"]
  R1 -->|"event stream"| G
  G --> OUT["/tmp/telemetry-stream.json"]
```

```show
title: One declarative collector running two subscriptions
text: "Simulated. gnmic reads /etc/gnmic/telemetry.yaml, opens one HTTP/2 session to r1, and multiplexes both subscriptions to a file output."
simulate:
  - caption: "gnmic loads /etc/gnmic/telemetry.yaml and sends if-counters (sample 3s) and if-state (target-defined) over one TLS/HTTP/2 connection."
    send:
      - {from: collector, to: r1, label: "if-counters + if-state", color: "#1c7ed6"}
    ports: {collector:eth1: {text: "2 subscriptions", tone: info}}
  - caption: "r1 streams tagged events back; gnmic writes each event with its subscription-name into /tmp/telemetry-stream.json."
    send:
      - {from: r1, to: collector, label: "if-state (sync)", color: "#2b8a3e"}
      - {from: r1, to: collector, label: "if-counters (3s)", color: "#e8590c", at: 0.7}
    ports: {collector:eth1: {text: "logging events", tone: ok}}
```

**Predict:** Look at the `outputs:` block in `/etc/gnmic/telemetry.yaml` below. Why does each JSON event written to `/tmp/telemetry-stream.json` include `"name": "if-counters"` or `"name": "if-state"`?

**Task 3.** On `collector`, create `/etc/gnmic/telemetry.yaml` with two subscriptions against `r1` (`192.168.1.1:57400`) — `if-counters` (`sample`, `3s`, `/interface[name=ethernet-1/2]/statistics`) and `if-state` (`target-defined`, `/interface[name=ethernet-1/2]/oper-state`) — and a `file` output writing `event` format to `/tmp/telemetry-stream.json`. Run `gnmic --config /etc/gnmic/telemetry.yaml subscribe` for 7 seconds and inspect the output.

```bash on:collector
cat > /etc/gnmic/telemetry.yaml <<'EOF'
username: admin
password: NokiaSrl1!
skip-verify: true
encoding: json_ietf

targets:
  r1:
    address: 192.168.1.1:57400

subscriptions:
  if-counters:
    paths:
      - /interface[name=ethernet-1/2]/statistics
    stream-mode: sample
    sample-interval: 3s
  if-state:
    paths:
      - /interface[name=ethernet-1/2]/oper-state
    stream-mode: target-defined

outputs:
  file-out:
    type: file
    filename: /tmp/telemetry-stream.json
    format: event
EOF

rm -f /tmp/telemetry-stream.json
timeout 7 gnmic --config /etc/gnmic/telemetry.yaml subscribe || true
tail -n 10 /tmp/telemetry-stream.json
```

Sample lines from `/tmp/telemetry-stream.json`:

```text
[{"name":"if-state","timestamp":1796069718144479258,"tags":{"interface_name":"ethernet-1/2","source":"r1","subscription-name":"if-state"},"values":{"/srl_nokia-interfaces:interface/oper-state":"up"}}]
[{"name":"if-counters","timestamp":1796069718153955980,"tags":{"interface_name":"ethernet-1/2","source":"r1","subscription-name":"if-counters"},"values":{"/srl_nokia-interfaces:interface/statistics/carrier-transitions":"1","/srl_nokia-interfaces:interface/statistics/in-packets":"14","/srl_nokia-interfaces:interface/statistics/out-packets":"13",...}}]
[{"name":"if-counters","timestamp":1796069721153923752,"tags":{"interface_name":"ethernet-1/2","source":"r1","subscription-name":"if-counters"},"values":{"/srl_nokia-interfaces:interface/statistics/carrier-transitions":"1","/srl_nokia-interfaces:interface/statistics/in-packets":"15","/srl_nokia-interfaces:interface/statistics/out-packets":"15",...}}]
```

Notice two details in the YAML collector output:

- `"if-state"` emitted **once** on initial sync (`oper-state: "up"`) and then stayed silent — proving SR Linux automatically chose `on-change` for `oper-state` under `target-defined`.
- `"if-counters"` fired every 3.000 seconds (`...718153955980`, `...721153923752`), carrying all counters under `statistics` in one JSON object with the `srl_nokia-interfaces:` module prefix (because `encoding: json_ietf` was set in the YAML). Notice `carrier-transitions: "1"` even remembers the link flap from Task 2!

### What happened

`gnmic` multiplexed both `if-counters` and `if-state` over one gRPC connection to `r1` and wrote structured JSON lines to `/tmp/telemetry-stream.json`. Each event is tagged with its subscription name (`"name": "if-counters"` or `"name": "if-state"`), the target source (`"source": "r1"`), the interface key (`"interface_name": "ethernet-1/2"`), and `r1`'s nanosecond timestamp — allowing downstream processors to route state alerts and counter metrics separately.

In production, swapping `type: file` for `type: prometheus` or `type: kafka` turns the exact same YAML file into a fleet-wide monitoring pipeline — without touching a single line of config on the routers.

<details class="deeper"><summary>Going deeper: dial-in versus dial-out telemetry</summary>

gNMI `Subscribe` is **dial-in**: the collector opens the TCP/TLS connection to each router's port `57400`. Some platforms also support **dial-out** (such as Cisco Model-Driven Telemetry over gRPC dial-out), where routers initiate outbound connections to a collector address. Dial-in keeps router configs clean (no collector Internet Protocol (IP) addresses hardcoded on every router); dial-out simplifies firewall traversal when routers sit behind Network Address Translation (NAT).

</details>

```quiz
question: "Why does each event carry name: if-counters or name: if-state?"
choices:
  - text: "gnmic tags every event with the subscription that produced it, so later processors can route them"
    correct: true
    why: "Counters and states can go to different places, metrics and alerts."
  - text: "r1 names its own messages"
    why: "The names come from the collector's YAML, not the router."
  - text: "They are YANG module names"
    why: "They're subscription names you chose in telemetry.yaml."
```

```quiz
question: "What does target-defined mode let r1 do for oper-state?"
choices:
  - text: "Choose per leaf: send states on change and sample counters on a timer"
    correct: true
    why: "The router picks the best mode for each leaf."
  - text: "Stop sending until the collector polls"
    why: "Target-defined is still a stream."
  - text: "Decide which collector receives the data"
    why: "The collector still dials in; the mode is about when to send."
```

## Implementation notes

- **SR Linux `target-defined` defaults.** On SR Linux 25.10, `target-defined` automatically delivers operational state leaves (`oper-state`, BGP `session-state`) `on-change` and statistics containers on a default sample interval, matching the OpenConfig gNMI specification.
- **Native vs OpenConfig paths.** This lab subscribes to SR Linux native paths (`/interface[name=ethernet-1/2]/...`). The `gnmic` collector and YAML structure are identical on OpenConfig targets (such as Junos) — only the path strings change (`/interfaces/interface[name=...]/state/counters`).
- **Why SR Linux, not FRR.** FRR does not ship a gNMI streaming server; monitoring FRR relies on SNMP, BGP Monitoring Protocol (BMP), or external exporters scraping `vtysh`.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check auto-telemetry
```

## Further consideration

1. You manage 400 data-center leaves, each with 64 ports. Compare the message rate of subscribing to every port's full `/statistics` container at 1 s versus 10 s versus 30 s. How do you decide which paths deserve a 1 s cadence?
2. An `on-change` stream disconnects silently because a firewall timed out the idle TCP session. How does the collector detect a dead silent stream, and what role do gRPC keepalives or `heartbeat-interval` play?
3. Why does gNMI include a `sync_response` message at the end of the initial `on-change` snapshot? What bug happens in a collector that forgets to wait for `sync_response` before triggering alerts?
4. When a link flaps and recovers in 500 ms, `on-change` delivers both events while a 5-minute poll sees nothing. What kind of fault is *still* invisible to interface `oper-state` on-change telemetry (think about silent packet drops or routing loops)?

## Reference

- [OpenConfig gNMI Specification §2.1, §3.5, §3.5.1.2, §3.5.1.5.2, §3.5.2.1, §3.5.2.3](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md): timestamps (time collected), `updates_only`, `sample_interval` 0 and `InvalidArgument`, `heartbeat_interval`, bundling, explicit deletes, `Subscribe` RPC, `stream`/`once`/`poll`, `sample`/`on-change`/`target-defined`, and `sync_response` (Concepts, Parts 1–3).
- [gnmi.proto](https://github.com/openconfig/gnmi/blob/master/proto/gnmi/gnmi.proto): `SubscribeRequest`, `SubscriptionList`, `Subscription`, `SubscribeResponse`, `Notification` and `Update` field numbers; `Mode` and `SubscriptionMode` values (Going deeper: field by field)
- [Prometheus `promql/functions.go`, `extrapolatedRate`](https://github.com/prometheus/prometheus/blob/main/promql/functions.go): how `rate()` handles counter resets (Going deeper).
- [RFC 7951 §6.1](https://www.rfc-editor.org/rfc/rfc7951#section-6.1): JSON encoding of 64-bit counter leaves as strings (Part 1).
- [gnmic Subscribe & Configuration Reference](https://gnmic.openconfig.net/): `--stream-mode`, `--sample-interval`, `--format event`, and YAML `targets`/`subscriptions`/`outputs` (Parts 1–3).
- [Nokia SR Linux Telemetry & gNMI Documentation](https://documentation.nokia.com/srlinux/): SR Linux streaming telemetry modes and path schema (Parts 1–3).
