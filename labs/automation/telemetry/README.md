# Streaming telemetry

## Before you start

- `auto-gnmi`: the gRPC Network Management Interface (gNMI) over gRPC, `Capabilities`, `Get`, `Set`,
  and `JSON_IETF` encoding.
- `auto-reading-gnmi-telemetry`: deeper dive into `Subscribe` modes (`ONCE`, `POLL`, `STREAM`), `sync_response`, router timestamps, and cadence sizing.
- `auto-primer`: overview of polling versus streaming telemetry and subscribe modes.

## Scenario

An operations host, `collector`, monitors the Nokia SR Linux router `r1` (`192.168.1.1:57400`). `r1` forwards traffic to its peer `r2` over `e1-2` (`10.0.1.0/31`). Both routers run SR Linux because it has a full Yet Another Next Generation (YANG) model and a gRPC Network Management Interface (gNMI) streaming server. FRRouting (FRR) has no native gNMI server; its twin lab, `auto-telemetry-frr`, uses Prometheus and BGP Monitoring Protocol (BMP) instead.

Unlike in `auto-gnmi`, `r1`'s gNMI server is already on, in `network-instance default` on port `57400`. Nothing is subscribing to `r1`'s counters or link state yet.

In this lab you replace periodic polling with gNMI `Subscribe`, in three steps:

1. Stream interface counters on a fixed cadence (`sample` mode).
2. Catch a brief link flap within moments (`on-change` mode).
3. Combine both in one declarative YAML Ain't Markup Language (YAML) collector file, using `target-defined` mode.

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

**Streaming telemetry** turns this around. The collector asks once, and the router then **pushes** updates as events happen or timers tick. No request is needed per update.

Polling was a choice, made for good reasons in its time. SNMP's 1990 specification, Request for Comments (RFC) 1157, set out to minimize the number and complexity of functions in each device's agent, which reduces the cost of developing agent software. It says detailed monitoring is done mainly by the management station polling, with a few unsolicited messages (traps) guiding when and where to poll, and that limiting those messages fits its goals of simplicity and low management traffic ([RFC 1157 §3.1, §3.2.3](https://www.rfc-editor.org/rfc/rfc1157.html)). The price is the blind spot between polls.

The alternative this lab uses is a publish/subscribe framework, with network elements themselves streaming structured data (see Background).

In gNMI this is the `Subscribe` Remote Procedure Call (RPC) (OpenConfig gNMI spec §3.5). The collector opens one long-lived gRPC stream to the router. That stream runs over Hypertext Transfer Protocol version 2 (HTTP/2), inside Transport Layer Security (TLS), on one Transmission Control Protocol (TCP) connection. The router fills each update straight from its operational state tree. For the full protocol walkthrough, see `auto-reading-gnmi-telemetry`.

Compare it with `Get`, which is one request and one response:

1. The collector sends one `SubscribeRequest`. It holds a `SubscriptionList`: the encoding, the list mode, an optional path `prefix`, and one or more `Subscription` paths, each with its own interval in nanoseconds.
2. The router answers with an ongoing sequence of `SubscribeResponse` messages on the same stream.
3. Each response carries a `Notification`: a 64-bit nanosecond `timestamp`, the changed path-value pairs, and any deleted paths.

The "Going deeper" fold at the end of Concepts lists these messages field by field.

### Subscribe modes: stream, sample, on-change, and target-defined

A `SubscribeRequest` sets a mode at two levels (gNMI spec §3.5.1.5). The first says how long the stream lives; the second says when each path is sent.

1. **SubscriptionList mode** (the whole request):
   - **`ONCE`**: send one complete snapshot of all requested paths, then `sync_response`, then close the stream.
   - **`POLL`**: keep the stream open, and send a fresh snapshot only when the collector sends a `Poll` message.
   - **`STREAM`**: keep the stream open and push updates for as long as it lasts.
2. **Stream subscription mode** (each path inside `STREAM`):
   - **`sample`**: push the value at a fixed interval (`--sample-interval 2s`), whether it changed or not. It suits **counters** (`in-packets`, `in-octets`, `out-discarded-packets`), which grow with every packet.
   - **`on-change`**: push the current value once, then a **`sync_response`** marker to say that snapshot is complete. After that, push **only** when the value changes. It suits **state** (`oper-state`, Border Gateway Protocol (BGP) `session-state`).
   - **`target-defined`**: let the router choose per leaf: `sample` for counters and `on-change` for state.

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

**Who holds the clock matters.** Every `SubscribeResponse` carries a 64-bit nanosecond **`timestamp`**. The **router** stamps it with the moment it sampled the leaf, not the moment the collector received it. So a rate (`delta octets / delta time`) stays accurate even if the management network delays a packet.

A worked example on `ethernet-1/2`:

| Sample | Router timestamp (s) | `in-octets` |
|---|---|---|
| first | `1796069702.053922958` | 1,000,000 |
| second, exactly 2 s later | `1796069704.053922958` | 1,250,000 |

With `r1`'s timestamps the rate is `(250,000 × 8) / 2.0 s = 1.0` megabits per second. Now say congestion on the management network delays the second packet by 400 milliseconds. A collector that used its own arrival clock would divide by `2.4 s` and report `0.83` megabits per second. That is a 17% error from jitter alone.

**Snapshot first, then changes.** Say a collector restarts and subscribes `on-change` to 500 interfaces. `r1` first sends the current `oper-state` of every port, then `sync_response: true` (gNMI spec §3.5.1.4). Only updates *after* `sync_response` are live transitions. A collector that respects this marker doesn't page the on-call engineer about ports that were shut down weeks ago.

**Silence is ambiguous.** A healthy `on-change` stream can stay silent for hours. gNMI defines two optional controls for this (gNMI spec §3.5.1.5.2):

- **`heartbeat_interval`** makes an `on-change` path resend its value at that interval, as proof of life, even when nothing changes.
- **`suppress_redundant`** lets a `sample` subscription skip a counter whose value has not moved since the last tick.

**What the collector writes.** The router sends binary Protocol Buffers (protobuf) messages. With `--format event`, `gnmic` flattens each notification into a JavaScript Object Notation (JSON) event object. The YANG list key `[name=ethernet-1/2]` becomes a label, `tags.interface_name`. The router's address becomes `tags.source`. The leaf values sit in a `values` map, ready for a time-series database.

**Cadence costs.** Every sample costs the router Central Processing Unit (CPU) time to build the update. It also costs bandwidth on the management Local Area Network (LAN) and storage writes on the collector. Take 400 leaf switches with 64 ports each: 25,600 ports. Sampling them every second means 25,600 snapshots per second, 10 times the load of sampling every 10 seconds. The design rule:

- Put **state** on `on-change`: no traffic when quiet, and an update as soon as the router sees something break.
- Give **counters** a `sample` interval that catches the bursts you care about without overloading the router or the collector.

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

## Part 1 — Sampling counters on a fixed cadence

### Pushing counters on a timer

Interface counters (`in-packets`, `out-octets`, `in-discarded-packets`) change with every packet. Subscribing to them `on-change` would flood the collector. Instead, `sample` mode tells `r1` to read the counter subtree on a steady timer and push each snapshot over the open gRPC stream.

With `--format event`, `gnmic` turns each `SubscribeResponse` into flat JSON events. Each event has a nanosecond timestamp, tags (`source`, `interface_name`, `subscription-name`) and a `values` map, ready for a time-series database or `jq`.

```show
title: Counters sampled every 2 seconds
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

```show
title: Three samples, two seconds apart
text: "What Task 1 wrote to /tmp/sample-counters.json while five pings crossed r1–r2."
simplifies: "Each sample is 18 events, one per counter; only in-packets and out-packets are kept, and the tags are left out."
scene: {type: terminal, host: "collector", prompt: "#", from: "auto-telemetry Task 1, gnmic 0.49.0 against SR Linux r1"}
simulate:
  - caption: "The first sample. Every event in it carries the same timestamp: r1 read all 18 counters at one moment."
    run:
      cmd: "cat /tmp/sample-counters.json"
      out: |
        "timestamp": 1797707342116545399,
          "/interface/statistics/in-packets": "6"
        "timestamp": 1797707342116545399,
          "/interface/statistics/out-packets": "8"
      hl: {"1797707342116545399": info}
  - caption: "2.000 seconds later by r1's clock, the next sample: the pings have moved both counters."
    run:
      out: |
        "timestamp": 1797707344117406692,
          "/interface/statistics/in-packets": "8"
        "timestamp": 1797707344117406692,
          "/interface/statistics/out-packets": "10"
      hl: {"1797707344117406692": info, "\"8\"": ok}
  - caption: "And again 2 seconds on. No request was sent between samples; r1 pushes on its timer."
    run:
      out: |
        "timestamp": 1797707346120573110,
          "/interface/statistics/in-packets": "12"
        "timestamp": 1797707346120573110,
          "/interface/statistics/out-packets": "14"
      hl: {"1797707346120573110": info, "\"12\"": ok}
```

**Predict:** If no traffic crosses `r1–r2` during a 6-second `sample` subscription with `--sample-interval 2s`, will `r1` stay silent or still push samples every 2 seconds?

**Task 1.** On `collector`, subscribe to `/interface[name=ethernet-1/2]/statistics` on `r1` in `sample` mode, every 2 seconds, for 6 seconds. Save the events (`--format event`) to `/tmp/sample-counters.json`. To watch `in-packets` and `out-packets` climb, you can run **Send 5 pings across r1–r2** from **Tests** while it runs.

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

You sent one `SubscribeRequest`, and `r1` pushed several counter snapshots 2 seconds apart. It did so even while the link was idle, because `sample` mode sends on its timer, changed or not. Every event carries `r1`'s own nanosecond `timestamp`, not the collector's arrival time. So jitter on the network between `r1` and `collector` doesn't distort a rate you compute from them.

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

`carrier-transitions`, one of the leaves you'll see in Part 3, is a counter of a different kind: it
counts events, not bytes. Its rate (transitions per minute) is a better flap detector than reading
`oper-state` at intervals.

</details>

> **Think about it:** The router's `timestamp` protects a rate from network jitter. What could still make it wrong? Think about the router's own clock, and how many routers feed one graph.

```quiz
question: "No traffic crosses r1–r2 during a sample subscription at 2 s. What does r1 send?"
choices:
  - text: "A sample every 2 seconds anyway, because sample mode emits on its timer"
    correct: true
    why: "Sample mode doesn't care whether values changed."
  - text: "Nothing, because the counters didn't change"
    why: "That's on-change behavior."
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

## Part 2 — On-change events

### Catching a 2-second fault that polling would miss

In real outages, links often flap for just a few seconds. That is long enough to drop routing adjacencies and reset TCP sessions, yet short enough to vanish between two 5-minute SNMP polls. An **`on-change`** subscription fixes this. `r1` sends the current state once, followed by `sync_response`. Then it stays silent until the leaf changes, and pushes the new value at once.

```show
title: On-change catches a 2-second flap
text: "Task 2's on-change stream, with a Get of the same leaf just before and just after it, as a poller would do."
simplifies: "Times are r1's timestamps (UTC), cut to milliseconds; the two Gets are 8 seconds apart here, not 5 minutes."
scene:
  type: lanes
  from: "auto-telemetry Task 2, gnmic 0.49.0 against SR Linux r1"
  lanes: [{r1: r1 ethernet-1/2}, {stream: on-change stream}, {poll: Get (a poll)}]
  slots: [{t1: "19:09:17.360"}, {t2: "19:09:17.423"}, {t3: "19:09:19.524"}, {t4: "19:09:21.685"}, {t5: "19:09:25.583"}]
simulate:
  - caption: "A Get reads oper-state: up. Then the on-change subscription opens and r1 sends the current value once."
    pins: {now: t2}
    mark: {poll.t1: {text: up, tone: ok}, stream.t2: {text: "up (snapshot)", tone: ok}, r1.t1: {text: up, tone: ok}}
  - caption: "ethernet-1/2 is disabled. Within milliseconds r1 pushes down, stamped with its own clock."
    pins: {now: t3}
    mark: {r1.t3: {text: admin disable, tone: bad}, stream.t3: {text: down, tone: bad}}
  - caption: "2.16 seconds later it is enabled again, and r1 pushes up."
    pins: {now: t4}
    mark: {r1.t4: {text: admin enable, tone: ok}, stream.t4: {text: up, tone: ok}}
  - caption: "The second Get reads up again. The poller saw up both times; only the stream saw the outage. The file holds three events."
    pins: {now: t5}
    mark: {poll.t5: {text: up, tone: ok}, stream.t5: {text: "3 events in file", tone: info}}
```

### What if a link flaps for only two seconds?

**Predict:** Starting with `ethernet-1/2` up, you open an `on-change` subscription to `/interface[name=ethernet-1/2]/oper-state`, disable `ethernet-1/2` for 2 seconds, and re-enable it. How many events in total (including the initial sync) should `/tmp/onchange-events.json` contain?

**Task 2.** On `collector`, start an 8-second `on-change` subscription to `/interface[name=ethernet-1/2]/oper-state`, writing to `/tmp/onchange-events.json`. While it runs, flap `r1`'s `ethernet-1/2` down for 2 seconds and back up. The block below does that with `gnmic set`; you can also right-click `r1–r2` in the topology and use **Take link down** / **Bring link up**. Then read the captured events.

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

`/tmp/onchange-events.json` holds exactly three events, each stamped to the nanosecond by `r1`:

1. the initial snapshot, `"up"`;
2. the change to `"down"`, two seconds later;
3. the recovery to `"up"`, two seconds after that.

Between those changes, `r1` sent no updates at all. A 5-minute poll would have seen `"up"` before and `"up"` after, and reported 100% uptime.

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

## Part 3 — One declarative collection pipeline

### Mixing counters and state at different cadences

On the command line, `gnmic` applies one `--stream-mode` to every path you give it. Production collectors are described in a declarative YAML file instead. The file binds several subscriptions, each with its own mode and cadence, to one or more targets. It also sends the stream to an output: a file, Prometheus, Kafka or InfluxDB.

In **`target-defined`** mode (gNMI spec §3.5.1.5.2), the collector lets the router choose the stream mode for each leaf. SR Linux serves state leaves such as `oper-state` `on-change`, and counter leaves on a sample interval.

```mermaid
flowchart LR
  CFG["/etc/gnmic/telemetry.yaml"] --> G["gnmic collector"]
  G -->|"if-counters (sample 3s)<br/>if-state (target-defined)"| R1["r1 :57400"]
  R1 -->|"event stream"| G
  G --> OUT["/tmp/telemetry-stream.json"]
```

```show
title: One declarative file drives the whole pipeline
text: "/etc/gnmic/telemetry.yaml from Task 3: who to ask, what to ask for, and where the events go."
simplifies: "The login lines (username, password, skip-verify, encoding) are left out of the tree."
scene:
  type: tree
  from: "auto-telemetry Task 3: telemetry.yaml, gnmic 0.49.0 output against SR Linux r1"
  nodes:
    - {id: file, label: telemetry.yaml}
    - {id: targets, parent: file, label: "targets:"}
    - {id: r1, parent: targets, label: "r1: 192.168.1.1:57400"}
    - {id: subs, parent: file, label: "subscriptions:"}
    - {id: cnt, parent: subs, label: "if-counters"}
    - {id: cntp, parent: cnt, label: ".../statistics"}
    - {id: st, parent: subs, label: "if-state"}
    - {id: stp, parent: st, label: ".../oper-state"}
    - {id: outs, parent: file, label: "outputs:"}
    - {id: fo, parent: outs, label: "file-out"}
simulate:
  - caption: "targets: one router, under the name r1. That name becomes the source tag on every event."
    mark: {r1: {text: "source: r1", tone: info}}
  - caption: "subscriptions: two, each with its own mode. if-counters samples every 3 s; if-state lets r1 choose (target-defined)."
    mark: {cnt: {text: sample 3s, tone: info}, st: {text: r1 picks the mode, tone: info}}
  - caption: "outputs: file-out writes each event as one JSON line to /tmp/telemetry-stream.json."
    mark: {fo: {text: "JSON lines (event)", tone: info}}
  - caption: "In 7 seconds: if-counters wrote 3 lines, 3.0 s apart; if-state wrote 1, the initial up, because r1 sends oper-state on change."
    mark: {cnt: {text: 3 events, tone: ok}, st: {text: "1 event (up)", tone: ok}}
```

**Predict:** Look at `/etc/gnmic/telemetry.yaml` below. Each JSON event written to `/tmp/telemetry-stream.json` will include `"name": "if-counters"` or `"name": "if-state"`. Where do those names come from, and why are they useful?

**Task 3.** On `collector`, create `/etc/gnmic/telemetry.yaml` for target `r1` (`192.168.1.1:57400`). It needs two subscriptions and one output:

| Name | Kind | Settings |
|---|---|---|
| `if-counters` | subscription | `sample` every `3s`, path `/interface[name=ethernet-1/2]/statistics` |
| `if-state` | subscription | `target-defined`, path `/interface[name=ethernet-1/2]/oper-state` |
| `file-out` | output | `file`, `event` format, to `/tmp/telemetry-stream.json` |

Then run `gnmic --config /etc/gnmic/telemetry.yaml subscribe` for 7 seconds and read the output.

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

Notice two details in the output:

- `"if-state"` sent **once**, at the initial sync (`oper-state: "up"`), and then stayed silent. That shows SR Linux chose `on-change` for `oper-state` under `target-defined`.
- `"if-counters"` fired every 3.000 seconds (`...718153955980`, `...721153923752`). Each event carries every counter under `statistics` in one JSON object. The paths have the `srl_nokia-interfaces:` module prefix because the file sets `encoding: json_ietf`. And `carrier-transitions: "1"` still remembers the link flap from Task 2.

### What happened

`gnmic` carried both `if-counters` and `if-state` over one gRPC connection to `r1`, and wrote JSON lines to `/tmp/telemetry-stream.json`. Each event is tagged with:

- its subscription name, from your file (`"name": "if-counters"` or `"name": "if-state"`);
- the target, by the name you gave it in `targets:` (`"source": "r1"`);
- the interface key (`"interface_name": "ethernet-1/2"`);
- `r1`'s nanosecond timestamp.

Those tags let later processors send state to alerting and counters to metrics. In production, you swap `type: file` for `type: prometheus` or `type: kafka`. The same YAML file then feeds a fleet-wide monitoring pipeline, without a single change on the routers.

#### What `collector` printed

The first 7 seconds of Task 3's pipeline. The collector writes each event as one line of JSON:

```text
collector# rm -f /tmp/telemetry-stream.json; timeout 7 gnmic --config /etc/gnmic/telemetry.yaml subscribe || true
received signal 'terminated'. terminating...
collector# cat /tmp/telemetry-stream.json
[{"name":"if-state","timestamp":1796793366857506523,"tags":{"interface_name":"ethernet-1/2","source":"r1","subscription-name":"if-state"},"values":{"/srl_nokia-interfaces:interface/oper-state":"up"}}]
[{"name":"if-counters","timestamp":1796793366868394189,"tags":{"interface_name":"ethernet-1/2","source":"r1","subscription-name":"if-counters"},"values":{"/srl_nokia-interfaces:interface/statistics/carrier-transitions":"1",...,"/srl_nokia-interfaces:interface/statistics/in-packets":"16",...,"/srl_nokia-interfaces:interface/statistics/out-packets":"15",...}}]
[{"name":"if-counters","timestamp":1796793369867904941,"tags":{"interface_name":"ethernet-1/2","source":"r1","subscription-name":"if-counters"},"values":{"/srl_nokia-interfaces:interface/statistics/carrier-transitions":"1",...,"/srl_nokia-interfaces:interface/statistics/in-packets":"16",...,"/srl_nokia-interfaces:interface/statistics/out-packets":"15",...}}]
[{"name":"if-counters","timestamp":1796793372868787734,"tags":{"interface_name":"ethernet-1/2","source":"r1","subscription-name":"if-counters"},"values":{"/srl_nokia-interfaces:interface/statistics/carrier-transitions":"1",...,"/srl_nokia-interfaces:interface/statistics/in-packets":"17",...,"/srl_nokia-interfaces:interface/statistics/out-packets":"15",...}}]
```

Each line is one event, tagged with the subscription that produced it. `if-state` appears once: the
initial snapshot of `oper-state`. Under `target-defined`, `r1` chose on-change for that leaf, and it
didn't change in 7 seconds, so nothing followed. `if-counters` arrives every 3 seconds: read
as seconds, the nanosecond timestamps are `...366.868`, `...369.868` and `...372.869`. Every
sample carries all 18 counters under `statistics` (trimmed here to three), whether they changed or
not. That is the cost of `sample` mode: between the second and third samples only
`in-packets` (and `in-octets` and `in-discarded-packets`) moved. No line in this output marks the
`sync_response`; the first event of each subscription is its initial snapshot, which that marker
would close.

<details class="deeper"><summary>Going deeper: dial-in versus dial-out telemetry</summary>

gNMI `Subscribe` is **dial-in**: the collector opens the TCP/TLS connection to each router's port `57400`. Some platforms also support **dial-out**, where the router opens the connection to a collector address (for example Cisco Model-Driven Telemetry over gRPC dial-out). Dial-in keeps router configurations clean: no collector Internet Protocol (IP) addresses hardcoded on every router. Dial-out makes firewalls easier to cross when routers sit behind Network Address Translation (NAT).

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

- **SR Linux `target-defined` defaults.** On SR Linux 25.10, `target-defined` sends operational state leaves (`oper-state`, BGP `session-state`) `on-change`, and statistics containers on a default sample interval. That matches the OpenConfig gNMI specification.
- **Native versus OpenConfig paths.** This lab subscribes to SR Linux native paths (`/interface[name=ethernet-1/2]/...`). On OpenConfig targets (such as Junos) the `gnmic` commands and YAML stay the same; only the path strings change (`/interfaces/interface[name=...]/state/counters`).
- **Why SR Linux, not FRR.** FRR does not ship a gNMI streaming server. Monitoring FRR relies on SNMP, BMP, or external exporters that scrape `vtysh`. The FRR twin, `auto-telemetry-frr`, builds that pipeline.

## Summary

- Polling every five minutes hides short faults and averages out bursts. With streaming telemetry
  the collector subscribes once and the router pushes updates.
- You subscribed to interface counters in sample mode, and the router sent them on its timer even
  when nothing had changed.
- Counters suit sampling on a timer, and states suit delivery on change. In target-defined mode the
  router makes that choice for each value.
- You caught a two-second link flap with an on-change subscription, which delivered the down and the
  up with nothing in between. A five-minute poll would have reported no outage.
- A stream starts with a snapshot, and a marker says when it is complete. Only what follows the
  marker is a live change.
- The router stamps each value when it collects it, so a slow management network does not distort a
  rate computed from those timestamps.
- One file described the whole pipeline, and the subscription names in each event kept counters and
  state apart without any change on the router.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Polling | Asking each router for its values again and again on a timer | Why polling misses events |
| Streaming telemetry | The collector asks once and the router then pushes updates | Why polling misses events |
| Subscribe | The gNMI call that opens one long-lived stream from router to collector | Why polling misses events |
| Stream mode | Keeps the stream open and pushes updates for as long as it lasts | Subscribe modes: stream, sample, on-change, and target-defined |
| Sample | Push the value at a fixed interval, whether it changed or not; suits counters | Subscribe modes: stream, sample, on-change, and target-defined |
| On change | Push the current value once, then only changes; suits states | Subscribe modes: stream, sample, on-change, and target-defined |
| Target defined | The router chooses sample or on change for each value | Subscribe modes: stream, sample, on-change, and target-defined |
| Sync response | The marker that says the first snapshot is complete | Subscribe modes: stream, sample, on-change, and target-defined |
| Router timestamp | The moment the router sampled a value, in nanoseconds | Router timestamps, sync_response, and cadence versus load |
| Heartbeat interval | Resends an unchanged value at an interval, as proof of life | Router timestamps, sync_response, and cadence versus load |
| Cadence | How often samples are taken, traded against load on router, network and collector | Router timestamps, sync_response, and cadence versus load |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check auto-telemetry
```

## Further consideration

1. You manage 400 data-center leaves, each with 64 ports. Compare the message rate of subscribing to every port's full `/statistics` container at 1 s versus 10 s versus 30 s. How do you decide which paths deserve a 1 s cadence?
2. An `on-change` stream disconnects silently because a firewall timed out the idle TCP session. How does the collector detect a dead silent stream, and what role do gRPC keepalives or `heartbeat_interval` play?
3. Why does gNMI include a `sync_response` message at the end of the initial `on-change` snapshot? What bug happens in a collector that forgets to wait for `sync_response` before triggering alerts?
4. When a link flaps and recovers in 500 ms, `on-change` delivers both events while a 5-minute poll sees nothing. What kind of fault is *still* invisible to interface `oper-state` on-change telemetry (think about silent packet drops or routing loops)?

## Background

**SNMP.** The specification that chose polling, RFC 1157, dates from May 1990. Its authors are J.
Case, M. Fedor, M. Schoffstall and J. Davin
([RFC 1157](https://www.rfc-editor.org/rfc/rfc1157.html)).

**Publish and subscribe.** At the North American Network Operators' Group (NANOG) meeting in San
Francisco in 2015, Anees Shaikh and Joshua George of Google proposed a publish/subscribe framework,
with network elements themselves streaming structured data
([Shaikh and George, NANOG 64, 2015](https://research.google/pubs/sdn-in-the-management-plane-openconfig-and-streaming-telemetry/)).

## Reference

- [OpenConfig gNMI Specification §2.1, §3.5, §3.5.1.2, §3.5.1.5.2, §3.5.2.1, §3.5.2.3](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md): timestamps (time collected), `updates_only`, `sample_interval` 0 and `InvalidArgument`, `heartbeat_interval`, bundling, explicit deletes, `Subscribe` RPC, `stream`/`once`/`poll`, `sample`/`on-change`/`target-defined`, and `sync_response` (Concepts, Parts 1–3).
- [gnmi.proto](https://github.com/openconfig/gnmi/blob/master/proto/gnmi/gnmi.proto): `SubscribeRequest`, `SubscriptionList`, `Subscription`, `SubscribeResponse`, `Notification` and `Update` field numbers; `Mode` and `SubscriptionMode` values (Going deeper: field by field)
- [Prometheus `promql/functions.go`, `extrapolatedRate`](https://github.com/prometheus/prometheus/blob/main/promql/functions.go): how `rate()` handles counter resets (Going deeper).
- [RFC 7951 §6.1](https://www.rfc-editor.org/rfc/rfc7951.html#section-6.1): JSON encoding of 64-bit counter leaves as strings (Part 1).
- [gnmic Subscribe & Configuration Reference](https://gnmic.openconfig.net/): `--stream-mode`, `--sample-interval`, `--format event`, and YAML `targets`/`subscriptions`/`outputs` (Parts 1–3).
- [Nokia SR Linux Telemetry & gNMI Documentation](https://documentation.nokia.com/srlinux/): SR Linux streaming telemetry modes and path schema (Parts 1–3).
- J. Case, M. Fedor, M. Schoffstall, J. Davin, ["RFC 1157: A Simple Network Management Protocol (SNMP)"](https://www.rfc-editor.org/rfc/rfc1157.html), May 1990: §3.1 (minimize the functions of the management agent), §3.2.3 (monitoring mainly by polling, a limited number of traps guiding it, for simplicity and low traffic) (Concepts: why polling misses events; Background).
- A. Shaikh and J. George, ["SDN in the Management Plane: OpenConfig and Streaming Telemetry"](https://research.google/pubs/sdn-in-the-management-plane-openconfig-and-streaming-telemetry/), NANOG 64, San Francisco 2015: a publish/subscribe framework for telemetry, streaming structured data from network elements (Concepts: why polling misses events; Background).
