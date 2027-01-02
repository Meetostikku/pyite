# Sample traces at the head and at the tail

## Introduction

**Where this picks up.** `trace-shop-instrument` and `trace-shop-slow-hop` traced every order in the shop; tracing's own story is in `trace-primer`, and `trace-reading-sampling` explained the two ways of keeping only some traces. This lab runs both on the shop.

**The problem.** Every trace kept costs something to send, receive and store, so a busy system keeps only a share. A fixed share keeps the same share of the rare orders that fail, which are the ones worth reading, and deciding on the failures means waiting until each order has finished. Google's Dapper tracer met the first half of that problem with its own fixed rate; a fold in the Concepts tells what happened.

**Where this lab fits.** This is the third of four labs in the `trace-shop` series, in "Tracing with OpenTelemetry". It comes after `trace-shop-slow-hop` and before `trace-shop-exemplars`, which keeps this lab's tail sampler on.

## Before you start

- `trace-reading-sampling`: head sampling, the sampled flag, parent-based samplers, and tail sampling in the Collector.
- `trace-shop-instrument`: the Collector's configuration file, and `trace-table`.
- `trace-shop-slow-hop`: reading a trace's client and server spans.

## Scenario

The shop is doing well, and tracing every order is starting to cost: every order is four spans to send, receive and store. The team wants to keep about one order in ten. But the orders they care about most are the rare ones that fail.

In this lab back fails one lookup in twenty, on purpose, and you try two ways of keeping 10%: deciding at the start of each order, in front's OpenTelemetry Software Development Kit (SDK), and deciding at the end, in the Collector, once the whole trace is known. Then you count which failed orders each one kept.

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| cli1 | a customer: `orders N` | | eth1 192.168.1.10/24 → r1 |
| front | the shop's web front, port 8080 | | eth1 192.168.2.10/24 → r1 |
| r1 | FRR, static routes | 10.255.0.1 | eth1 192.168.1.1/24 → cli1, eth2 192.168.2.1/24 → front, eth3 192.168.9.1/24 → obs, eth4 10.0.12.0/31 → r2 |
| obs | the OpenTelemetry Collector (its counters on 127.0.0.1:8888) and Jaeger; `trace-table` | | eth1 192.168.9.10/24 → r1 |
| r2 | FRR, static routes | 10.255.0.2 | eth1 10.0.12.1/31 → r1, eth2 192.168.3.1/24 → back |
| back | the stock service, port 8081 | | eth1 192.168.3.10/24 → r2 |

The lab starts where `trace-shop-slow-hop` ended: no delay on any link, back's lookup at 5 ms, both services tracing every order.

## Concepts for this lab

**Head sampling, in the SDK.** The SDK decides when a trace's first span starts, before anything is known about how the order will go. `OTEL_TRACES_SAMPLER` picks the sampler ([SDK environment variables](https://opentelemetry.io/docs/specs/otel/configuration/sdk-environment-variables/)); its default is `parentbased_always_on`.

| Value | What it does |
|---|---|
| `always_on`, `always_off` | keep every trace, or none |
| `traceidratio` | keep a share of traces, `OTEL_TRACES_SAMPLER_ARG` between 0 and 1, decided from the trace ID |
| `parentbased_traceidratio` | if the span has a parent, do what the parent did (its sampled flag); if it is a root span, decide by ratio |
| `parentbased_always_on` | follow the parent; keep every root (the default) |

front starts each order's root span, so front decides. back runs the default, `parentbased_always_on`: it follows the sampled flag that arrives in `traceparent`, so it keeps exactly the orders front kept. Without that, front and back would each keep a different 10%, and almost no trace would be whole.

**A rare event in a quiet service.** The shop is a quiet service with a rare event, one failed lookup in twenty, and this lab shows what a fixed share does to it. Google's Dapper tracer met the same problem with its first fixed rate (see the fold below).

<details class="deeper"><summary>Going deeper: one in ten, against one in a thousand</summary>

**One in ten, against one in a thousand.** Google's Dapper tracer sampled far harder: its first production version kept on average one trace in 1,024 for every process, which worked for busy services because the events worth seeing still turned up often enough to be caught. Quiet services could miss important events at that rate, which is why its authors were moving to sampling a target number of traces per unit of time instead of a fixed share ([Sigelman et al., 2010](https://static.googleusercontent.com/media/research.google.com/en//archive/papers/dapper-2010-1.pdf), §4.4).

</details>

A span that isn't sampled still exists in the code: it has a trace ID, its context still propagates, but the SDK doesn't record it or send it. front's log line says `sampled=0` for such an order.

**Tail sampling, in the Collector.** The Collector's `tail_sampling` processor holds every span of a trace for `decision_wait` after the trace's first span arrives, then asks its **policies** whether to keep the trace. Each policy votes; if any says sample, the trace is kept ([tail sampling processor](https://github.com/open-telemetry/opentelemetry-collector-contrib/blob/v0.167.0/processor/tailsamplingprocessor/README.md), "Policy Decision Flow"). Its defaults are a `decision_wait` of 30 seconds and room for 50,000 traces; this lab uses 5 seconds. It has to see every span of a trace, so with several Collectors every span of one trace must go to the same one (its README's "Statefulness" warning).

| Policy type | Keeps a trace when |
|---|---|
| `status_code` | a span has one of the listed statuses, here `ERROR` |
| `latency` | the trace lasted longer than `threshold_ms` |
| `probabilistic` | it falls in the share `sampling_percentage` (a percentage of all traces) |

## Part 1 — Make some orders fail

**Task 1.** On `back`, fail 5% of lookups, and restart:

```bash on:back
sed -i 's/^SHOP_ERROR_PCT=.*/SHOP_ERROR_PCT=5/' /etc/shop.env
shop restart
```

back now answers 500 to about one lookup in twenty and sets `Error` on its server span; front answers the customer 502 and sets `Error` on its own two spans. `SHOP_ERROR_PCT` is a random draw per lookup, so a run of 200 orders gets about 10 failures, more or fewer. One failure in this lab's capture, in back's log and in front's:

```text
2026-12-25 03:17:54,838 stock code=500 trace_id=0eaa150f8ab64e0417e5c2ed5f414d8a span_id=55249db1923aef15
2026-12-25 03:17:54,844 order item=206 code=502 ms=16.6 sampled=1 trace_id=0eaa150f8ab64e0417e5c2ed5f414d8a span_id=a40227171a6623ab
```

```show
title: "A failed order, as the services record it"
text: "Step through what back and front do when back's lookup fails."
simplifies: "One failed order; the codes are those back.py and front.py set."
scene:
  type: ladder
  from: "trace-shop capture, Dec 25 (dispatch 20261224-181641-build-obs-tracing)"
  parties: [{cli: "cli1"}, {front: "front"}, {back: "back"}]
simulate:
  - caption: "An order arrives; front calls back with the traceparent header."
    send: [{from: cli, to: front, label: "GET /order"}, {from: front, to: back, label: "GET /stock + traceparent"}]
  - caption: "back's random draw fails: it sets its server span's status to Error and answers 500."
    mark: {back: {text: "span: Error", tone: bad}}
    send: [{from: back, to: front, label: "500"}]
  - caption: "front marks its client span and its server span Error too, and answers the customer 502. The trace has three Error spans."
    mark: {front: {text: "2 spans: Error", tone: bad}}
    send: [{from: front, to: cli, label: "502"}]
```

```quiz
question: "back's lookup fails for one order. Which spans of that trace end with status Error?"
choices:
  - text: "back's GET /stock server span, and front's GET /stock client span and GET /order server span"
    correct: true
    why: "back sets Error on its server span and answers 500; front sets Error on both its spans and answers 502. The trace has three Error spans."
  - text: "Only back's server span, since back is where it failed"
    why: "front sees the 500 and marks its own spans too, so the failure shows from the root span down."
  - text: "Only front's GET /order, the span the customer's 502 belongs to"
    why: "back marks its own server span when its draw fails, before front ever sees the answer."
```

## Part 2 — Head sampling: decide at the start

**Task 2.** On `front`, keep one root trace in ten:

```bash on:front
sed -i '/^OTEL_TRACES_SAMPLER/d' /etc/shop.env
printf 'OTEL_TRACES_SAMPLER=parentbased_traceidratio\nOTEL_TRACES_SAMPLER_ARG=0.1\n' >> /etc/shop.env
shop restart
```

The `sed` line first removes any sampler lines already there, so running the task twice doesn't add two.

**Task 3.** On `cli1`, send 200 orders; then count what front kept, on `front`, and what Jaeger has, on `obs`:

```bash on:cli1
orders 200
```

```bash on:front
tail -200 /var/log/shop/front.log | grep -c 'sampled=1'
tail -200 /var/log/shop/front.log | grep -c 'code=502'
tail -200 /var/log/shop/front.log | grep 'code=502' | grep -c 'sampled=1'
```

```bash on:obs
trace-table --last 200 --minutes 1 --rows 3
```

From this lab's capture, what `orders` and the three counts on front printed:

```text
200 answers: 190
502 answers: 10
ms: min 7.5  median 9.4  p95 25.5  max 70.2
```

```text
15
10
2
```

front's log showed 15 of the 200 orders with `sampled=1`, near the 10% asked for, and of the 10 failed orders, **two** were among them. The Collector's counter of accepted spans rose by 60, from 972 to 1032: 15 traces of 4 spans. Eight failed orders out of ten left no trace at all. (In the capture, `trace-table` ran more than a minute after the orders, and its one-minute window found no traces; run it right after them.)

```show
title: "200 orders, head sampling at 10%"
text: "What each place saw of Task 3's 200 orders."
simplifies: "Counts from this lab's capture; yours differ: the failures and the 10% are random draws."
scene: {type: table, from: "trace-shop capture, Dec 25 (dispatch 20261224-181641-build-obs-tracing)"}
tables:
  "head sampling":
    columns: [count, orders, failed]
    rows:
      - ["sent by cli1", "200", "10"]
      - ["sampled by front", "15", "2"]
      - ["spans to the Collector", "60", ""]
simulate:
  - caption: "front decided at the root span, from the trace ID alone: 15 of 200, near 10%."
    mark: {"head sampling": {"sampled by front": {orders: info}}}
  - caption: "back followed each decision through traceparent's sampled flag, so each kept trace is whole: 4 spans each, 60 in all."
    mark: {"head sampling": {"spans to the Collector": {orders: ok}}}
  - caption: "The decision came before anyone knew the order would fail: 2 of the 10 failures were kept, about the share of everything."
    mark: {"head sampling": {"sampled by front": {failed: bad}, "sent by cli1": {failed: warn}}}
```

```quiz
question: "front samples 10% at the head and back runs the default sampler. Why does back keep exactly the traces front kept, and not a different 10%?"
choices:
  - text: "back's default sampler is parent-based: it follows the sampled flag in the traceparent header front sends"
    correct: true
    why: "parentbased_always_on keeps a span whose parent was sampled and drops one whose parent wasn't. Only a root span is decided by the sampler's own rule."
  - text: "The Collector drops back's spans for traces it has no front spans for"
    why: "This Collector has no sampling yet in Part 2; it passes on whatever arrives."
  - text: "back reads OTEL_TRACES_SAMPLER_ARG from front over the network"
    why: "Settings don't travel; only the span context does, in traceparent."
```

## Part 3 — Tail sampling: decide at the end

Now let front record everything again, and move the decision to the Collector, which sees each trace whole.

**Task 4.** On `front`, remove the sampler lines and restart; on `obs`, give the Collector a tail sampler and restart it:

```bash on:front
sed -i '/^OTEL_TRACES_SAMPLER/d' /etc/shop.env
shop restart
```

```bash on:obs
cat > /etc/otel/collector.yaml <<'YAML'
receivers:
  otlp:
    protocols:
      http:
        endpoint: 0.0.0.0:4318
processors:
  tail_sampling:
    decision_wait: 5s
    policies:
      - name: errors
        type: status_code
        status_code: {status_codes: [ERROR]}
      - name: slow
        type: latency
        latency: {threshold_ms: 200}
      - name: one-in-ten
        type: probabilistic
        probabilistic: {sampling_percentage: 10}
exporters:
  otlp_grpc/jaeger:
    endpoint: 127.0.0.1:14317
    tls:
      insecure: true
service:
  pipelines:
    traces:
      receivers: [otlp]
      processors: [tail_sampling]
      exporters: [otlp_grpc/jaeger]
YAML
otelcol-k8s validate --config /etc/otel/collector.yaml
kill $(pidof otelcol-k8s); sleep 1
nohup otelcol-k8s --config /etc/otel/collector.yaml > /var/log/otel/collector.log 2>&1 &
```

| Setting | Meaning |
|---|---|
| `decision_wait: 5s` | hold a trace's spans 5 seconds after its first one arrives, then decide |
| `errors` | keep every trace with a span whose status is `ERROR` |
| `slow` | keep every trace longer than 200 ms |
| `one-in-ten` | keep 10% of all traces, whatever else they are |
| `processors: [tail_sampling]` | the processor runs only because the traces pipeline names it |

**Task 5.** On `cli1`, the same 200 orders; then, on `obs`, read the tail sampler's counters:

```bash on:cli1
orders 200
```

```bash on:obs
curl -s http://127.0.0.1:8888/metrics | grep -E '^otelcol_processor_tail_sampling_(global_)?count_traces_sampled'
```

```text
otelcol_processor_tail_sampling_count_traces_sampled{decision="not_sampled",policy="errors",sampled="false"} 187
otelcol_processor_tail_sampling_count_traces_sampled{decision="not_sampled",policy="one-in-ten",sampled="false"} 180
otelcol_processor_tail_sampling_count_traces_sampled{decision="not_sampled",policy="slow",sampled="false"} 200
otelcol_processor_tail_sampling_count_traces_sampled{decision="sampled",policy="errors",sampled="true"} 13
otelcol_processor_tail_sampling_count_traces_sampled{decision="sampled",policy="one-in-ten",sampled="true"} 20
otelcol_processor_tail_sampling_global_count_traces_sampled{decision="not_sampled",sampled="false"} 168
otelcol_processor_tail_sampling_global_count_traces_sampled{decision="sampled",sampled="true"} 32
```

Read it per policy. In this lab's capture, 13 of the 200 orders failed (`orders` printed `502 answers: 13`), and the `errors` policy voted to keep all 13. `slow` kept none: no order took 200 ms. `one-in-ten` voted for 20.

The global line counts traces kept by at least one policy: 32, one fewer than 13 + 20, so one failed order was also in the one in ten. The Collector received every span (its `otelcol_receiver_accepted_spans` counter, which starts at zero when the Collector restarts, stood at 800, 200 orders × 4) and sent 128 on to Jaeger: the 32 kept traces.

`trace-table --last 30` showed the newest 30 of them, 12 with an error.

One of the failed orders the tail sampler kept, the last `code=502` line in front's log, opened from front through Jaeger's Application Programming Interface (API) with `curl -s http://obs:16686/api/v3/traces/<trace ID> | jq -c '.result.resourceSpans[] | .scopeSpans[].spans[] | {name, kind, status}'`:

```text
trace c1f454df4eee413d3f20d192cb515606
{"name":"reserve stock","kind":1,"status":{}}
{"name":"GET /stock","kind":2,"status":{"message":"stock lookup failed","code":2}}
{"name":"GET /stock","kind":3,"status":{"code":2}}
{"name":"GET /order","kind":2,"status":{"code":2}}
```

Status code 2 is `Error` in the OpenTelemetry Protocol (OTLP): back's server span, with the message back.py sets, and front's two spans, as Part 1 described. The lookup's own span stays unset.

```show
title: "The same 200 orders, at the head and at the tail"
text: "Part 2's head sampler against Part 3's tail sampler: what each kept."
simplifies: "Counts from this lab's capture; the failures are a random 5%, so the two runs had 10 and 13."
scene: {type: table, from: "trace-shop capture, Dec 25 (dispatch 20261224-181641-build-obs-tracing)"}
tables:
  "kept of 200 orders":
    columns: [measure, head 10%, tail]
    rows:
      - ["failed orders", "10", "13"]
      - ["failed and kept", "2", "13"]
      - ["traces kept", "15", "32"]
      - ["spans sent by the services", "60", "800"]
simulate:
  - caption: "Both kept a small share of the orders: 15 and 32 of 200."
    mark: {"kept of 200 orders": {"traces kept": info}}
  - caption: "The head sampler decided before the failure happened: 2 failures in 10 kept. The tail sampler decided after: all 13."
    mark: {"kept of 200 orders": {"failed and kept": {head 10%: bad, tail: ok}}}
  - caption: "The price: with tail sampling every span still leaves the services and reaches the Collector, 800 against 60. Only Jaeger's side is smaller."
    mark: {"kept of 200 orders": {"spans sent by the services": {tail: warn}}}
```

```show
title: Every span still reaches the Collector
text: "With tail sampling, send orders: OTLP traffic to obs is as busy as with no sampling, since the decision is made there."
live:
  link: obs:eth1
  filter: tcp port 4318
  label: OTLP/HTTP
  color: "#7048e8"
```

```quiz
question: "The tail sampler's counters said `errors` kept 13 traces and `one-in-ten` 20, but the global count of kept traces was 32. Why not 33?"
choices:
  - text: "One failed order was also in the one in ten: both policies voted to keep it, and it is one trace"
    correct: true
    why: "Each policy counts its own votes. A trace is kept once if any policy votes for it, so the global count doesn't add the overlap twice."
  - text: "One trace arrived after decision_wait and was dropped"
    why: "A trace that both policies voted for is kept. The per-policy counters already show the votes."
  - text: "The `slow` policy voted against one of the 33 and won"
    why: "None of this lab's three policies can veto: a `status_code`, `latency` or `probabilistic` policy only votes to keep or not, and one keep is enough. (Only a `drop` policy can overrule a keep.) `slow` voted for none here."
```

```quiz
question: "The team wanted tracing to cost less. With tail sampling, what got smaller?"
choices:
  - text: "What reaches Jaeger: 128 of the 800 spans the Collector received"
    correct: true
    why: "The decision is made in the Collector, after it has received every span. Only the kept traces go on to Jaeger."
  - text: "What the services send: front and back send only the kept traces"
    why: "They send every span: the Collector can't decide about a trace it hasn't seen. Its receiver counted 800, 200 orders of 4 spans."
  - text: "Nothing: tail sampling keeps every trace and only marks the interesting ones"
    why: "It drops the traces no policy voted for: 168 of the 200 here."
```

## Summary

- You sampled the same shop twice, once at the start of each order in front's SDK and once at the end in the Collector, and counted what each kept of 200 orders.
- The head sampler kept 15 orders, near the 10% asked for, but only 2 of the 10 that failed: it decides before anyone knows how the order will go.
- back needed no ratio of its own. Its default sampler follows the flag front sends, so every kept trace was whole.
- The tail sampler kept all 13 failed orders of its run, because it decides once the whole trace is known.
- A trace is kept if any policy votes for it, so the total kept can be smaller than the votes added up: 32 traces from 13 and 20 votes.
- Tail sampling saves only behind the Collector. The services sent 800 spans, against 60 with head sampling, and Jaeger received 128.
- An order that isn't sampled still has a trace ID, and front still logs it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Head sampling | Deciding in the SDK when a trace's first span starts | Concepts for this lab |
| Sampled flag | The mark in the request's trace header that tells the next service whether this trace is kept | Concepts for this lab |
| Parent-based sampler | A sampler that does what the span's parent did, and applies its own rule only to root spans | Concepts for this lab |
| Tail sampling | Deciding in the Collector, after it has held the trace's spans for a set wait | Concepts for this lab |
| Policy | One rule of the tail sampler, which votes on each trace | Concepts for this lab |
| Status Error | What back and front set on their spans when a lookup fails; the errors policy looks for it | Part 1 — Make some orders fail |
| Accepted spans | The Collector's count of spans that reached it, kept or not | Part 2 — Head sampling: decide at the start |
| Global count | The tail sampler's count of traces kept by at least one policy | Part 3 — Tail sampling: decide at the end |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check trace-shop-sampling
```

## Security lens

- **What sampling changes for an investigation:** with head sampling, nine requests in ten leave no trace. A security team asking "what did this one request do?" may find nothing; keep the log lines, which carry the trace ID even when the trace wasn't kept.
- **What tail sampling holds:** the Collector keeps every span in memory for `decision_wait`, attributes included. Size it, and protect it, as a store of everything.
- **What an attacker could do:** a client that sets the sampled flag in its own `traceparent` can make a parent-based service record every one of its requests, and fill the trace store. The World Wide Web Consortium (W3C) Trace Context Recommendation's security section names this risk for any public service that naively continues traces with the sampled flag set, and suggests tracing authenticated and unauthenticated requests differently, or rate-limiting what is recorded ([W3C Trace Context](https://www.w3.org/TR/trace-context/), §7.2). Services facing the Internet usually start a new trace rather than trust an incoming one.

## Further consideration

1. With head sampling, how would you keep every failed order anyway, without moving the decision to the Collector? What would back have to do?
2. The tail sampler's `slow` policy kept nothing in Task 5. What would it have kept with `trace-shop-slow-hop`'s 40 ms delay on, and how many traces would Jaeger then get?
3. The shop grows to three Collectors behind a load balancer. Why would tail sampling break, and what would you put in front of them?

## Reference

- [SDK environment variables](https://opentelemetry.io/docs/specs/otel/configuration/sdk-environment-variables/): `OTEL_TRACES_SAMPLER` and `OTEL_TRACES_SAMPLER_ARG` (Part 2).
- [Sampling](https://opentelemetry.io/docs/concepts/sampling/): head and tail sampling (Concepts).
- [Tail sampling processor 0.167.0](https://github.com/open-telemetry/opentelemetry-collector-contrib/blob/v0.167.0/processor/tailsamplingprocessor/README.md): `decision_wait`, policies, how they combine, statefulness (Part 3).
- [W3C Trace Context](https://www.w3.org/TR/trace-context/): the sampled flag, §3.2.2.5.1 (Part 2); denial of service through the sampled flag, §7.2 (Security lens).
- Benjamin H. Sigelman et al., [Dapper, a Large-Scale Distributed Systems Tracing Infrastructure](https://static.googleusercontent.com/media/research.google.com/en//archive/papers/dapper-2010-1.pdf), Google Technical Report dapper-2010-1, April 2010: uniform and adaptive sampling, §4.4 (Concepts).
