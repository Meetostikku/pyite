# Tracing troubleshooting: the missing service, the broken trace and the failures nobody kept

## Introduction

**Where this picks up.** `trace-primer` told tracing's story, and the `trace-shop` series built tracing into a two-part shop: spans from its two services, through the OpenTelemetry Collector, to Jaeger, with a tail sampler deciding what to keep. This lab keeps that network and that pipeline, and hands you tickets about it.

**Why hop by hop.** A trace is only as complete as the path its spans take: each service has to make them, send them and pass the context on, and the Collector has to receive, keep and forward them. When something is missing in the trace store, the store can't say where it got lost. Each hop has its own evidence, and the Concepts lay them out in order, with a fold on how Google's Dapper tracer had a pipeline of hops too.

**Where this lab fits.** This is the last lesson of "Tracing with OpenTelemetry", after the `trace-shop` series (`trace-shop-exemplars` is its last lab).

## Before you start

- The `trace-shop` series, all four steps: the shop's OpenTelemetry Software Development Kit (SDK) settings, the OpenTelemetry Collector and Jaeger, `trace-table`, the `traceparent` header on the wire, and the Collector's tail sampler. This lab's network is that shop's network, with three things broken.
- `trace-primer` and `trace-reading-sampling`: context propagation, and how a tail sampler's policies decide.

## Scenario

The shop's tracing was set up last week by a colleague who has since moved team. Customers on `cli1` order all the time, about five orders a second, and back fails about one lookup in twenty, as it does in `trace-shop-sampling`. Three tickets are open:

1. **"back isn't in Jaeger."** Jaeger's service list shows front and nothing else. back's team says their tracing is on.
2. **"Traces stop at front."** (Found once ticket 1 is fixed.) front's traces end at its call to back, and back's spans are in traces of their own.
3. **"We never see failed orders."** The Collector is meant to keep every failed order's trace. Jaeger has hardly any, though front's log shows a 502 every few seconds.

| Node | Role | Interfaces |
|---|---|---|
| cli1 | the customers: `orders --background` runs from the start | eth1 192.168.1.10/24 → r1 |
| front | the shop's web front, port 8080; settings in `/etc/shop.env` | eth1 192.168.2.10/24 → r1 |
| r1 | FRR, static routes | eth1 192.168.1.1/24, eth2 192.168.2.1/24, eth3 192.168.9.1/24, eth4 10.0.12.0/31 → r2 |
| obs | the Collector (`/etc/otel/collector.yaml`, its counters on 127.0.0.1:8888) and Jaeger (16686); `trace-table` | eth1 192.168.9.10/24 → r1 |
| r2 | FRR, static routes | eth1 10.0.12.1/31 → r1, eth2 192.168.3.1/24 → back |
| back | the stock service, port 8081; settings in `/etc/shop.env` | eth1 192.168.3.10/24 → r2 |

Each ticket is closed when Jaeger shows what's missing and the fix is where the fault was: change the setting that is wrong, not another one around it, and keep the tail sampler's other policies as they are.

## Concepts for this lab

### Follow the span one hop at a time

Every span in this network takes the same path, and each hop has its own evidence:

| Hop | Where to look |
|---|---|
| the service makes spans | `shop status`: the `OTEL_*` settings the SDK starts with; its logs in `/var/log/shop/`, where the service and the SDK write |
| the SDK sends them, in the OpenTelemetry Protocol (OTLP) | on the node: `tcpdump -ni eth1 host 192.168.9.10`; what it connects to, and what answers |
| the Collector receives them | on obs: `ss -ltn` (what it listens on); `otelcol_receiver_accepted_spans` and `otelcol_receiver_refused_spans` on 127.0.0.1:8888 |
| the Collector decides | `otelcol_processor_tail_sampling_count_traces_sampled`, per policy |
| the Collector sends them on | `otelcol_exporter_sent_spans`, `otelcol_exporter_send_failed_spans` |
| Jaeger stores them | `curl -s 127.0.0.1:16686/api/v3/services`; `trace-table`; the Jaeger page |

<details class="deeper"><summary>Going deeper: Dapper's pipeline of hops</summary>

**A pipeline of hops in Dapper.** Google's Dapper tracer had a pipeline of hops too, three of them: each program wrote its span data to local log files, Dapper daemons and collection infrastructure pulled it from every production host, and it was then written to one of several regional repositories ([Sigelman et al., 2010](https://static.googleusercontent.com/media/research.google.com/en//archive/papers/dapper-2010-1.pdf), §2.5). OpenTelemetry's stages have different names, but the principle is the same.

</details>

Each hop is a separate program with its own settings and its own counters, and a span can stop at any of them.

Start where the ticket says the span is missing and walk back towards the service. The fault is between the last hop where you saw it and the first where you didn't.

```show
title: "A span's path, and where each ticket says it's missing"
text: "The hops one span takes in this network. Each ticket says something is missing at the right-hand end; finding the hop where it goes wrong is the ticket."
simplifies: "Where each span goes missing is not shown: finding it is the ticket."
scene:
  type: lanes
  from: "trace-troubleshooting: the path of one span, after the trace-shop series"
  lanes: [{span: one span}]
  slots: [{sdk: SDK}, {net: network}, {col: Collector}, {tail: tail sampler}, {jae: Jaeger}]
simulate:
  - caption: "The service's SDK makes the span, with the settings it read from /etc/shop.env when it started."
    pins: {now: sdk}
    mark: {span.sdk: {text: "made, queued", tone: info}}
  - caption: "Every few seconds the SDK sends a batch over OTLP, to the endpoint in its settings."
    pins: {now: net}
    mark: {span.net: {text: "OTLP sent", tone: info}}
  - caption: "The Collector's receiver accepts it, and counts it."
    pins: {now: col}
    mark: {span.col: {text: accepted, tone: info}}
  - caption: "The tail sampler holds the trace for 5 seconds, then its policies vote. Only kept traces go on."
    pins: {now: tail}
    mark: {span.tail: {text: "kept?", tone: warn}}
  - caption: "Jaeger stores what the Collector sends, and shows it by service and trace."
    pins: {now: jae}
    mark: {span.jae: {text: stored, tone: info}}
```

### Missing, or in the wrong place

A span you can't find can be missing for different reasons, and each leaves different evidence:

- **Never sent, or sent nowhere.** The SDK is off, or sends to an address or port that doesn't take it. Evidence: the SDK's own error messages; a capture that shows the connection refused; the Collector's counters not moving.
- **Sent, but in another trace.** It arrived and is stored, but it doesn't share its trace ID with its caller's spans, so it starts a trace of its own. Evidence: the service is in Jaeger, but its spans have no parent; on the wire, the request between the services carries no trace context.
- **Sent and received, but not kept.** A sampler decided against it. Evidence: the receiver's counter goes up, the sampler's votes say no, the exporter sends less than came in.

### Two ports, two encodings

The OpenTelemetry Protocol (OTLP) has two transports ([OTLP specification](https://opentelemetry.io/docs/specs/otlp/)): gRPC Remote Procedure Calls (gRPC), on port 4317 by default, and the Hypertext Transfer Protocol (HTTP), on port 4318, with the path `/v1/traces`. A Collector's `otlp` receiver takes one or both, as its configuration says, and an exporter must speak the one its endpoint expects. In the shop, the SDKs' exporter is the HTTP one (`opentelemetry-exporter-otlp-proto-http`), and `OTEL_EXPORTER_OTLP_ENDPOINT` is its base address; the SDK appends `/v1/traces` ([OTLP exporter configuration](https://opentelemetry.io/docs/specs/otel/protocol/exporter/)).

### What decides the headers

`propagate.inject` writes whatever the SDK's **propagators** write. They come from `OTEL_PROPAGATORS`, a comma-separated list; its default is `tracecontext,baggage`, the World Wide Web Consortium (W3C) Trace Context headers and W3C Baggage ([SDK environment variables](https://opentelemetry.io/docs/specs/otel/configuration/sdk-environment-variables/)). The receiving side extracts with its own propagators: both ends must share at least the one that carries the trace.

## Part 1 — Ticket 1: back isn't in Jaeger

### Where to look

1. On `obs`: is there anything from back at all? `curl -s http://127.0.0.1:16686/api/v3/services | jq .`
2. On `back`: does its SDK run, and where does it send? `shop status`. Has anything been written about exporting in back's logs, `/var/log/shop/`?
3. On `obs`: does anything from back arrive? `tcpdump -ni eth1 -c 10 host 192.168.3.10`. And what does obs listen on? `ss -ltn`.
4. Compare what back sends to with what obs takes.

**Task 1.** Find why back's spans never reach the Collector, and fix it on the node where it's wrong. Then check that back is in Jaeger's service list.

```show
title: "What back sends, against what obs takes"
text: "The settings and listeners to compare for ticket 1, one hop at a time."
simplifies: "The values aren't shown: reading them is the ticket."
scene: {type: table, from: "trace-troubleshooting: back's shop status, obs's ss -ltn and the Collector's receivers"}
tables:
  "ticket 1":
    columns: [hop, look at, shows]
    rows:
      - ["back's SDK", "shop status", "endpoint"]
      - ["back's logs", "/var/log/shop/", "export errors?"]
      - ["the wire", "tcpdump on obs", "SYN, answer?"]
      - ["obs", "ss -ltn", "listening ports"]
      - ["Collector", "collector.yaml", "receiver protocols"]
simulate:
  - caption: "Start with what back's SDK was told: the endpoint it sends to, scheme, host and port."
    mark: {"ticket 1": {"back's SDK": info}}
  - caption: "The SDK says when an export fails. Read why."
    mark: {"ticket 1": {"back's logs": warn}}
  - caption: "On obs, see what back's connections look like on the wire: a handshake that completes, or one that is refused."
    mark: {"ticket 1": {"the wire": info}}
  - caption: "Then what obs really listens on, and which OTLP transports the Collector's receiver takes. Compare with the first row."
    mark: {"ticket 1": {"obs": info, "Collector": info}}
```

## Part 2 — Ticket 2: traces stop at front

### Where to look

1. On `obs`: `trace-table --last 10 --rows 10 --minutes 2`. Does front's call to back have a back span in the same trace?
2. In Jaeger's page, open one of front's traces and one of back's from the same second. Compare their trace IDs, and the parent of back's server span.
3. On `r1`: look at one request between them on the wire: `tcpdump -A -ni eth4 -c 6 tcp port 8081 and greater 100`. Which headers does front's request carry?
4. Compare front's and back's settings side by side (`shop status` on each). Which of them could change what a request carries? (The Concepts.)

**Task 2.** Find why back's spans don't join front's traces, and fix it where it's wrong. Then check that `trace-table` shows a back span in front's traces again.

```show
title: The requests from front to back
text: "Watch front's calls to back as they cross r1's link to r2. Each one is a GET /stock; its headers are what ticket 2 is about."
live:
  link: r1:eth4
  filter: tcp port 8081
  label: GET /stock
  color: "#1971c2"
```

## Part 3 — Ticket 3: we never see failed orders

### Where to look

1. On `front`: how many orders failed recently? `tail -500 /var/log/shop/front.log | grep -c code=502`.
2. On `obs`: how many traces with an error does Jaeger have? `trace-table --last 500 --rows 1 --minutes 2`.
3. On `obs`: the tail sampler's votes per policy: `curl -s http://127.0.0.1:8888/metrics | grep tail_sampling_count`. Which policy is meant to keep the failed orders, and how often does it vote to?
4. Read that policy in `/etc/otel/collector.yaml`. What must be true of a trace for it to match? Is that true of the failed orders?

**Task 3.** Find why the failed orders aren't kept and fix that policy, without changing the others. Check the file with `otelcol-k8s validate --config /etc/otel/collector.yaml`, then restart the Collector:

```bash on:obs
kill $(pidof otelcol-k8s); sleep 1
nohup otelcol-k8s --config /etc/otel/collector.yaml > /var/log/otel/collector.log 2>&1 &
```

```show
title: "Reading a tail sampler's policies"
text: "How to read each policy of a tail sampler against the traces it's meant to keep."
simplifies: "General method; this Collector's own policies are in /etc/otel/collector.yaml."
scene: {type: table, from: "tail sampling processor 0.167.0 README: policy types and the decision flow"}
tables:
  "a policy":
    columns: [part, ask]
    rows:
      - ["name", "what is it meant to keep?"]
      - ["type", "what does it test?"]
      - ["sub-policies", "must all match, or one?"]
      - ["its counter", "how often does it vote yes?"]
simulate:
  - caption: "Each policy has a name, which its counters use, and a type, which says what it tests."
    mark: {"a policy": {"name": info, "type": info}}
  - caption: "Some types combine others: read each sub-policy, and what the combination needs of a trace."
    mark: {"a policy": {"sub-policies": info}}
  - caption: "Any policy voting yes keeps a trace. A policy that never votes yes, for traces you know exist, doesn't match them."
    mark: {"a policy": {"its counter": bad}}
```

## Summary

- Every span takes the same path: the service's SDK, the network, the Collector's receiver, its sampler, its exporter, then Jaeger. Each hop has its own settings and its own evidence.
- The fault is between the last hop where you saw the span and the first where you didn't, so walk back from where it is missing.
- A span you can't find was never sent, was stored in another trace, or was received and not kept. Each case leaves different evidence.
- The Collector's counters, at its receiver, its sampler and its exporter, show how many spans each stage took in, kept and sent on.
- Each ticket is closed by changing the one setting that is wrong, where the fault is, and not another around it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Hop | One stage of a span's path, a place where it can stop | Follow the span one hop at a time |
| Receiver counters | The Collector's counts of spans it accepted and refused | Follow the span one hop at a time |
| Exporter counters | The Collector's counts of spans it sent on and failed to send | Follow the span one hop at a time |
| Broken trace | Spans of one request stored under different trace IDs | Missing, or in the wrong place |
| Not kept | Received by the Collector, then decided against by a sampler | Missing, or in the wrong place |
| OTLP | The OpenTelemetry Protocol, in which the SDK sends its spans to the Collector | Follow the span one hop at a time |
| Policy | One rule of a tail sampler; any policy that votes yes keeps the trace | Part 3 — Ticket 3: we never see failed orders |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check trace-troubleshooting
```

## Security lens

- **The trace path carries data:** spans hold attributes such as the item ordered, and the Collector and Jaeger here take OTLP without encryption or authentication. On a real network, the Collector's receiver uses Transport Layer Security (TLS), and the store's page sits behind a login.
- **Silent failures:** an SDK that can't export doesn't stop the service, by design. Watch the Collector's receiver counters per service, or the gap goes unnoticed until someone needs a trace.
- **Trust at the edge:** the propagator reads whatever `traceparent` a caller sends. A service facing the Internet usually starts a new trace instead of joining one a stranger made up.

## Further consideration

1. Ticket 1's fault left no trace in the Collector's counters at all. Which counter or alert, and on which node, would have caught it the day it started?
2. In ticket 2, could the fix have been made on back's side alone? What would that have cost the other services that call back?
3. Ticket 3's policy was written in valid YAML (YAML Ain't Markup Language): `otelcol-k8s validate` accepted it. What test of a Collector's configuration would catch a policy that matches nothing it should?

## Reference

- [OTLP specification](https://opentelemetry.io/docs/specs/otlp/): ports 4317 and 4318, `/v1/traces` (Part 1).
- [OTLP exporter configuration](https://opentelemetry.io/docs/specs/otel/protocol/exporter/): the endpoint and the path appended to it (Part 1).
- [SDK environment variables](https://opentelemetry.io/docs/specs/otel/configuration/sdk-environment-variables/): `OTEL_PROPAGATORS` (Part 2).
- [W3C Trace Context](https://www.w3.org/TR/trace-context/): `traceparent` (Part 2).
- [Tail sampling processor 0.167.0](https://github.com/open-telemetry/opentelemetry-collector-contrib/blob/v0.167.0/processor/tailsamplingprocessor/README.md): policy types and the decision flow (Part 3).
- Benjamin H. Sigelman et al., [Dapper, a Large-Scale Distributed Systems Tracing Infrastructure](https://static.googleusercontent.com/media/research.google.com/en//archive/papers/dapper-2010-1.pdf), Google Technical Report dapper-2010-1, April 2010: the three-stage collection pipeline, §2.5 (Concepts).
