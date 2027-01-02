# Instrument the shop and read one request as a trace

## Introduction

**Where this picks up.** `trace-primer` told tracing's story, from Google's Dapper to Jaeger, OpenTelemetry and the World Wide Web Consortium (W3C) Trace Context header, and `trace-reading-sampling` asked which traces to keep. This series builds it on a real network: a two-part web shop whose spans go through the OpenTelemetry Collector to Jaeger.

**What instrumenting means.** A service is traced only if its code makes spans, and a trace is whole only if every service on the request's path does: one service left out leaves a hole, as the primer put it. The shop's two services already contain that code, with the OpenTelemetry Software Development Kit (SDK) turned off, so you turn tracing on with settings, not with new code. That off switch has a precedent at Google, told in a fold in the Concepts.

**Where it's used today.** Instrumenting by hand, as the shop does, is one way; OpenTelemetry also offers zero-code solutions for several languages, Python, Java and Go among them, which add instrumentation to an application without changing its code ([OpenTelemetry languages](https://opentelemetry.io/docs/languages/)).

**Where this lab fits.** This is the first of four labs in the `trace-shop` series, in "Tracing with OpenTelemetry". The next ones keep the same shop: `trace-shop-slow-hop` finds a slow link, `trace-shop-sampling` keeps only some traces, and `trace-shop-exemplars` goes from an alert to one order's trace.

## Before you start

- `trace-primer`: spans, traces, the parent of a span, span kinds, and how the `traceparent` header carries a trace from one service to the next.
- `auto-observability-primer`: metrics scraped by Prometheus. A trace answers a different question: where one request spent its time.
- A Linux shell, and enough Python to follow a dozen commented lines. You read the services' code but don't change it.
- `tcp-connections` (optional): what a connection's handshake costs. The next step, `trace-shop-slow-hop`, leans on it.

## Scenario

A small web shop runs in two parts. **front** answers customers' web requests, in the Hypertext Transfer Protocol (HTTP), on port 8080: for every order it asks **back**, the stock service on port 8081 behind another router, whether the item is there. When an order is slow, the team can see that front was slow, but not whether the time went in front, in back or on the network between them.

Your job: turn on tracing in both parts. Every order should become one **trace** in Jaeger, with the time each part spent, and the two parts' records joined into one picture.

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| cli1 | a customer: `orders N` sends N orders to front | | eth1 192.168.1.10/24 → r1 |
| front | the shop's web front, `front.py` on port 8080 (pyite/otel) | | eth1 192.168.2.10/24 → r1 |
| r1 | FRR, static routes | 10.255.0.1 | eth1 192.168.1.1/24 → cli1, eth2 192.168.2.1/24 → front, eth3 192.168.9.1/24 → obs, eth4 10.0.12.0/31 → r2 |
| obs | the OpenTelemetry Collector (OpenTelemetry Protocol, OTLP, over HTTP on 4318) and Jaeger (the trace store, its web page on 16686) | | eth1 192.168.9.10/24 → r1 |
| r2 | FRR, static routes | 10.255.0.2 | eth1 10.0.12.1/31 → r1, eth2 192.168.3.1/24 → back |
| back | the stock service, `back.py` on port 8081 (pyite/otel) | | eth1 192.168.3.10/24 → r2 |

Every order from `cli1` goes to front, and front's call to back crosses r1's link to r2. Both services already run, with the OpenTelemetry Software Development Kit (SDK) built in but turned off. Jaeger already runs on `obs`; the Collector in front of it, which takes spans in the OpenTelemetry Protocol (OTLP), doesn't yet. Every node keeps Coordinated Universal Time (UTC).

## Concepts for this lab

**The three pieces.** A service is **instrumented** when its code creates spans: front.py and back.py call the OpenTelemetry Application Programming Interface (API) at the start and end of each piece of work. The **SDK** behind that API decides which spans to keep, batches them and sends them out. It sends them in OTLP, here over HTTP to port 4318 ([OTLP specification](https://opentelemetry.io/docs/specs/otlp/), "OTLP/HTTP Default Port"). The **OpenTelemetry Collector** receives them, can change, sample or copy them, and sends them on; here to **Jaeger**, which keeps them in memory and draws them.

```mermaid
flowchart LR
  C["cli1<br/>orders"] -->|"GET /order"| F["front.py<br/>SDK: spans"]
  F -->|"GET /stock<br/>+ traceparent"| B["back.py<br/>SDK: spans"]
  F -.->|"OTLP/HTTP :4318"| O["Collector on obs"]
  B -.->|"OTLP/HTTP :4318"| O
  O -.->|"OTLP/gRPC :14317"| J["Jaeger on obs<br/>memory, web page :16686"]
```

**Settings come from the environment.** The OpenTelemetry SDKs read a common set of environment variables ([SDK environment variables](https://opentelemetry.io/docs/specs/otel/configuration/sdk-environment-variables/)). In this lab, each service's are in `/etc/shop.env`, and `shop restart` starts it again with them:

| Variable | Meaning here |
|---|---|
| `OTEL_SERVICE_NAME` | the `service.name` on every span: `front` or `back` |
| `OTEL_SDK_DISABLED` | `true` makes the SDK a no-op for every signal: the code still calls the API, nothing is recorded or sent |
| `OTEL_EXPORTER_OTLP_ENDPOINT` | where to send: a base address, to which the SDK adds `/v1/traces` for spans over HTTP |

**Why an off switch.** With the SDK disabled, the code still calls the tracing API, so turning tracing on needs no change to the code, only to its settings. Google's Dapper tracer had an off switch too (see the fold below).

<details class="deeper"><summary>Going deeper: Dapper's off switch</summary>

**The off switch in Dapper.** Tracing that ships turned off has a precedent. Google's Dapper tracer could be switched off as a production safety measure, and was off by default in its early days, until its team trusted its stability and low overhead. Later, when a service owner turned it off, it was usually over worries about overhead, and every such change the team had looked into was reverted once the real overhead was measured ([Sigelman et al., 2010](https://static.googleusercontent.com/media/research.google.com/en//archive/papers/dapper-2010-1.pdf), §3.2).

</details>

**The batch.** The SDK doesn't send each span as it ends. Its batch span processor collects them and sends at least every 5,000 milliseconds, or sooner once 512 are waiting (the specification's defaults for `OTEL_BSP_SCHEDULE_DELAY` and `OTEL_BSP_MAX_EXPORT_BATCH_SIZE`). So a trace shows up in Jaeger a few seconds after the order.

**What Jaeger is.** Jaeger v2 is built on the OpenTelemetry Collector's framework ([Jaeger documentation](https://www.jaegertracing.io/docs/latest/), "About"): the same receivers and exporters, plus a storage and a query service. In this lab it keeps traces in memory, which its documentation says is lost when the process exits ([memory storage](https://www.jaegertracing.io/docs/latest/storage/memory/)). That's fine for a lab, not for production.

## Part 1 — The Collector

Start with the middle of the pipeline. Its configuration is one file, in three parts: what it receives, where it sends, and a **pipeline** that joins them.

```bash on:obs
cat /etc/otel/collector.yaml
```

```yaml
# The OpenTelemetry Collector on obs: spans come in over OTLP/HTTP from front and back,
# and go out over OTLP/gRPC to Jaeger, on this node.
receivers:
  otlp:
    protocols:
      http:
        endpoint: 0.0.0.0:4318
exporters:
  otlp_grpc/jaeger:
    endpoint: 127.0.0.1:14317
    tls:
      insecure: true
service:
  pipelines:
    traces:
      receivers: [otlp]
      exporters: [otlp_grpc/jaeger]
```

| Part | Meaning |
|---|---|
| `receivers: otlp: protocols: http` | accept OTLP over HTTP, on every address of `obs`, port 4318 |
| `exporters: otlp_grpc/jaeger` | send OTLP over gRPC Remote Procedure Calls (gRPC) to Jaeger on this node. The name after `/` is your own; `otlp_grpc` is the exporter's type |
| `tls: insecure: true` | no Transport Layer Security (TLS) on this hop: it never leaves `obs` |
| `service: pipelines: traces` | spans from the `otlp` receiver go to the `otlp_grpc/jaeger` exporter. A component that no pipeline names is never started |

**Task 1.** On `obs`, check the file, then start the Collector in the background:

```bash on:obs
otelcol-k8s validate --config /etc/otel/collector.yaml
nohup otelcol-k8s --config /etc/otel/collector.yaml > /var/log/otel/collector.log 2>&1 &
ss -ltn | grep -E ':4318 |:8888 '
```

```text
LISTEN 0      4096       127.0.0.1:8888       0.0.0.0:*
LISTEN 0      4096               *:4318             *:*
```

`validate` prints nothing when the file is good. Port 4318 is the receiver. Port 8888, on the loopback only, is the Collector's own metrics: counters of what it accepted and sent, which the **Tests** panel reads ("obs: what the Collector received and sent").

`otelcol-k8s` is one of the Collector's official builds, the one meant for Kubernetes, which this image ships because it has the processors the sampling step needs at about half the size of the full contrib build. The configuration is the same for every build.

<details class="deeper"><summary>Going deeper: names the Collector warns about</summary>

In Collector 0.167.0 the exporter's old name `otlp` still works, but the Collector's log says it is deprecated and to use `otlp_grpc`. Many examples on the web also put a `batch` processor in every pipeline; the Collector's log says that processor is deprecated too, in favor of batching in the exporter ([Deprecating the Collector Batch Processor](https://opentelemetry.io/blog/2026/collector-batching-migration/)). In this lab's capture, a test file with both, on obs, logged (cut at the right):

```text
2026-12-25T02:51:35.008Z	warn	builders/builders.go:40	"otlp" alias is deprecated; use "otlp_grpc" instead	...
2026-12-25T02:51:35.013Z	warn	batchprocessor@v0.167.0/batch_processor.go:172	The batch processor is deprecated. Use exporter-level batching or the queue_batch processor. See https://opentelemetry.io/blog/2026/collector-batching-migration/	...
```

This lab's file uses neither, and `grep -i warn /var/log/otel/collector.log` printed nothing in the capture. Run it to see what your Collector thinks of its file.

</details>

```show
title: "The Collector's file, part by part"
text: "Step through /etc/otel/collector.yaml: what each part does with a span."
simplifies: "The traces pipeline only; the Collector can run metrics and logs pipelines side by side."
scene: {type: table, from: "trace-shop capture, Dec 25 (dispatch 20261224-181641-build-obs-tracing)"}
tables:
  "collector.yaml":
    columns: [part, name, does]
    rows:
      - ["receiver", "otlp (http)", "listens on 0.0.0.0:4318"]
      - ["exporter", "otlp_grpc/jaeger", "sends to 127.0.0.1:14317"]
      - ["pipeline", "traces", "otlp → otlp_grpc/jaeger"]
simulate:
  - caption: "The receiver is the door: front and back send their spans to obs:4318, over OTLP/HTTP."
    mark: {"collector.yaml": {"receiver": ok}}
  - caption: "The exporter is the way out: Jaeger's own OTLP receiver, over gRPC, on obs's loopback."
    mark: {"collector.yaml": {"exporter": info}}
  - caption: "The pipeline joins them. Here nothing happens in between; in trace-shop-sampling a processor goes between the two and decides what to keep."
    mark: {"collector.yaml": {"pipeline": warn}}
```

```quiz
question: "You add a second receiver, `otlp/grpc` on port 4317, to the receivers block of collector.yaml but leave the traces pipeline as it is. What happens to port 4317?"
choices:
  - text: "Nothing listens on it: no pipeline names the new receiver, so the Collector never starts it"
    correct: true
    why: "A component only runs when a pipeline in the service block names it. Defining it under receivers is not enough."
  - text: "It listens, and its spans go to Jaeger through the traces pipeline"
    why: "The traces pipeline lists only `otlp`. Spans can only flow through a receiver the pipeline names."
  - text: "The Collector refuses to start until the receiver is removed"
    why: "An unused component isn't an error; it simply isn't started."
```

## Part 2 — Turn the SDK on

Both services run, and answer orders, but their SDK is off. Look at front's settings and code first.

```bash on:front
shop status
```

```text
front: running (process 75)
OTEL_SERVICE_NAME=front
OTEL_SDK_DISABLED=true
OTEL_EXPORTER_OTLP_ENDPOINT=http://obs:4318
SHOP_BACK=http://back:8081
```

The part of `/opt/shop/front.py` that makes the spans of one order:

```python
provider = TracerProvider(resource=Resource.create())        # service.name from OTEL_SERVICE_NAME
provider.add_span_processor(BatchSpanProcessor(OTLPSpanExporter()))   # sends to OTEL_EXPORTER_OTLP_ENDPOINT/v1/traces
trace.set_tracer_provider(provider)
tracer = trace.get_tracer("shop.front")
...
with tracer.start_as_current_span("GET /order", kind=SpanKind.SERVER) as span:
    with tracer.start_as_current_span("GET /stock", kind=SpanKind.CLIENT) as call:
        headers = {}
        propagate.inject(headers)                 # adds traceparent: 00-<trace id>-<span id>-<flags>
        req = urllib.request.Request(f"{BACK}/stock?item={item}", headers=headers)
```

| Line | What it does |
|---|---|
| `TracerProvider(resource=Resource.create())` | the SDK; the **resource** says who makes the spans (`service.name` and the SDK's own name and version) |
| `BatchSpanProcessor(OTLPSpanExporter())` | batches finished spans and sends them over OTLP/HTTP |
| `get_tracer("shop.front")` | the **instrumentation scope**: which code made the span, shown with it |
| `start_as_current_span("GET /order", kind=SERVER)` | a span for the whole order, as the server of cli1's request |
| `start_as_current_span("GET /stock", kind=CLIENT)` | inside it, a child span for the call to back |
| `propagate.inject(headers)` | writes the current span's context into the request's headers, so back can join the trace |

back.py does the mirror image: `propagate.extract(self.headers)` reads the header, its `GET /stock` server span takes front's call as its parent, and a child span, `reserve stock`, covers the lookup itself.

**Task 2.** On `back` and on `front`, turn the SDK on and restart:

```bash on:back
sed -i 's/^OTEL_SDK_DISABLED=true/OTEL_SDK_DISABLED=false/' /etc/shop.env
shop restart
```

```bash on:front
sed -i 's/^OTEL_SDK_DISABLED=true/OTEL_SDK_DISABLED=false/' /etc/shop.env
shop restart
```

```text
front: stopped
front: started (process 426) on port 8080 with:
OTEL_SERVICE_NAME=front
OTEL_SDK_DISABLED=false
OTEL_EXPORTER_OTLP_ENDPOINT=http://obs:4318
SHOP_BACK=http://back:8081
```

In this lab's capture front's restart took 2.28 seconds and back's 0.98. Half a second of that is `shop`'s own pause after stopping the old process; the rest is the new one starting, until its port listens.

```show
title: Spans on their way to the Collector
text: "After Task 2, send a few orders (Part 3): each service's SDK posts its batch of spans to obs:4318 a few seconds later. Each burst is one batch."
live:
  link: obs:eth1
  filter: tcp port 4318
  label: OTLP/HTTP
  color: "#7048e8"
simulate:
  - caption: "cli1 sends an order. front's SDK opens a GET /order server span for it."
    send: [{path: [cli1, r1, front], label: GET /order, color: "#1c7ed6"}]
  - caption: "front calls back for stock, with the traceparent header carrying the trace. back's GET /stock span takes front's call as its parent, and reserve stock covers the lookup."
    send:
      - {path: [front, r1, r2, back], label: "GET /stock + traceparent", color: "#1c7ed6"}
      - {path: [back, r2, r1, front], label: stock, color: "#2b8a3e", at: 1.4}
  - caption: "The finished spans don't leave yet. Each SDK's batch span processor holds them, and sends at least every 5,000 ms or once 512 are waiting."
    ports: {front:eth1: {text: spans in batch, tone: info}}
  - caption: "A few seconds later each service posts its batch to the Collector at obs:4318, over OTLP/HTTP, and the trace appears in Jaeger."
    send:
      - {path: [front, r1, obs], label: OTLP batch, color: "#7048e8"}
      - {path: [back, r2, r1, obs], label: OTLP batch, color: "#7048e8", at: 0.5}
    ports: {front:eth1: null}
```

```quiz
question: "Right after Task 2 you send one order and look in Jaeger at once. Its trace isn't there; a few seconds later it is. Why the wait?"
choices:
  - text: "The batch span processor holds finished spans and sends them at least every 5,000 ms, or once 512 are waiting"
    correct: true
    why: "`BatchSpanProcessor` doesn't send each span as it ends. One order's four spans wait in the batch until the schedule delay runs out."
  - text: "The SDK is still disabled until the first order arrives"
    why: "`shop restart` started the service with `OTEL_SDK_DISABLED=false`. A disabled SDK would never send the trace, not send it late."
  - text: "Jaeger stores a trace only after all its spans are a minute old"
    why: "Jaeger stores spans as the Collector sends them. The delay is in the SDK's batch, before the spans leave the service."
```

## Part 3 — One order, one trace

**Task 3.** On `cli1`, send 20 orders:

```bash on:cli1
orders 20
```

```text
200 answers: 20
ms: min 8.9  median 13.8  p95 32.8  max 81.0
```

`orders` prints how many orders got each HTTP answer, then their times in milliseconds: the fastest, the median, the 95th percentile (p95, 19 of 20 were faster) and the slowest. Then, on `obs`, read the newest traces from Jaeger's API:

```bash on:obs
trace-table --last 20 --rows 5
```

```text
trace          front      call      back   network  status
7416c4fb        17.3      17.2      15.0       2.2  ok
f9658833         7.8       7.7       5.3       2.4  ok
1e5e8ffc        11.9      11.8       9.2       2.6  ok
9331bbce        37.5      37.4      18.4      19.0  ok
9db38b62         7.5       7.3       5.0       2.3  ok
median          10.7      10.5       5.9       3.4  of the last 20 traces, 0 with an error
```

`trace-table` is this lab's own reader (`/usr/local/bin/trace-table`, about 60 lines of Python: `cat` it). For each trace it prints the first 8 hexadecimal digits of the trace ID, then three spans' durations in milliseconds: **front**, front's `GET /order` server span; **call**, front's `GET /stock` client span, the call to back as front timed it; **back**, back's `GET /stock` server span, the same call as back timed it; and **network**, call minus back. The table above is from this lab's capture; your numbers differ a little. The newest trace is the last row.

Now open one trace whole. Pick a trace ID from front's log, which writes one line per order with it:

```bash on:front
tail -1 /var/log/shop/front.log
```

```text
2026-12-25 02:58:04,005 order item=154 code=200 ms=7.6 sampled=1 trace_id=9db38b6264d4191ff7f0f32cbe6ce8eb span_id=3add0068c8c657b7
```

and ask Jaeger for it, on `obs` (with your own trace ID):

```bash on:obs
curl -s http://127.0.0.1:16686/api/v3/traces/9db38b6264d4191ff7f0f32cbe6ce8eb | \
  jq -c '.result.resourceSpans[] | .scopeSpans[].spans[] | {name, kind, spanId, parentSpanId}'
```

```text
{"name":"reserve stock","kind":1,"spanId":"7572b75c4cc5ffbb","parentSpanId":"35ec045c0a704231"}
{"name":"GET /stock","kind":2,"spanId":"35ec045c0a704231","parentSpanId":"8ef47c0092efcfb9"}
{"name":"GET /stock","kind":3,"spanId":"8ef47c0092efcfb9","parentSpanId":"3add0068c8c657b7"}
{"name":"GET /order","kind":2,"spanId":"3add0068c8c657b7","parentSpanId":null}
```

The answer is OTLP's own layout in JavaScript Object Notation (JSON): `resourceSpans`, one per service, each with its resource (`service.name`), then `scopeSpans`, one per tracer, then the spans. `kind` is a number: 1 internal, 2 server, 3 client; the root span's `parentSpanId` is `null`. Jaeger 2.23 answers this API, version 3, at `/api/v3/`; in this lab's capture the older `/api/services` answered 404 and `/api/v3/services` 200. The same trace drawn: [Open Jaeger](web:obs:16686), choose **front** under Service and press **Find Traces**.

```show
title: "Order 9db38b62, span by span"
text: "The four spans of one order on a time line, from the trace Jaeger returned. Each column is 1 millisecond."
simplifies: "Times rounded to the column; the exact durations are in the captions."
scene:
  type: lanes
  from: "trace-shop capture, Dec 25: trace 9db38b62... (dispatch 20261224-181641-build-obs-tracing)"
  lanes: [{fo: "front GET /order"}, {fc: "front GET /stock"}, {bs: "back GET /stock"}, {br: "back reserve"}]
  slots: [{t0: "0"}, {t1: "1"}, {t2: "2"}, {t3: "3"}, {t4: "4"}, {t5: "5"}, {t6: "6"}, {t7: "7 ms"}]
  items:
    - {id: order, lane: fo, at: t0, span: 8, text: "7.5 ms SERVER"}
    - {id: call, lane: fc, at: t0, span: 8, text: "7.3 ms CLIENT", hidden: true}
    - {id: srv, lane: bs, at: t2, span: 5, text: "5.0 ms SERVER", hidden: true}
    - {id: work, lane: br, at: t2, span: 5, text: "4.9 ms", hidden: true}
simulate:
  - caption: "The root span: front's whole answer to cli1, 7.5 ms. It has no parent, and its span ID, 3add0068..., is the one in front's log line."
    mark: {order: info}
  - caption: "Its child, front's call to back: 7.3 ms as front timed it. Its parent is 3add0068..., the root."
    add: [call]
  - caption: "back's server span starts 1.5 ms after the call began and lasts 5.0 ms. Its parent, 8ef47c00..., is front's client span: back learned that ID from the traceparent header."
    add: [srv]
    mark: {srv: ok}
  - caption: "back's own child span, the lookup, is 4.9 ms of back's 5.0. The other 2.3 ms of the call were outside back: the connection, the request and the answer crossing r1 and r2."
    add: [work]
    mark: {call: warn}
```

The times come from the span's `startTimeUnixNano` and `endTimeUnixNano` in the same answer: front's client span ran from ...3997589709 to ...4004932236 nanoseconds, back's server span from ...3999115994 to ...4004121744.

```quiz
question: "front's GET /stock client span lasted 7.3 ms; back's GET /stock server span lasted 5.0 ms. Where did the other 2.3 ms go?"
choices:
  - text: "Outside back's own code: connecting, the request and the answer crossing the network, and back's server reading the request before its span started"
    correct: true
    why: "A client span runs from before the request is sent until the answer is read. The server span covers only what the server's code did. The difference is everything in between."
  - text: "Into back's reserve stock span, which isn't counted in its parent"
    why: "reserve stock (4.9 ms) is inside back's server span (5.0 ms); a child's time is part of its parent's."
  - text: "Into the Collector, which delays spans before Jaeger stores them"
    why: "Sending spans happens later, in the background, from the batch. It doesn't change a span's start and end times."
```

## Part 4 — The header that joins two services

back only knew its parent because front told it, in the request. Look at that request on r1's link to r2.

**Task 4.** On `r1`, capture the requests to back while cli1 sends two orders:

```bash on:r1
timeout 10 tcpdump -i eth4 -A -s 0 -c 20 'tcp dst port 8081' | grep -a -i -E 'GET /stock|traceparent'
```

```bash on:cli1
orders 2
```

```text
tcpdump: verbose output suppressed, use -v[v]... for full protocol decode
listening on eth4, link-type EN10MB (Ethernet), snapshot length 262144 bytes
20 packets captured
20 packets received by filter
0 packets dropped by kernel
..*....UGET /stock?item=209 HTTP/1.1
Traceparent: 00-6b6a7deff27ec1d20282ba708759a58b-679c7b4876882913-03
....3...GET /stock?item=387 HTTP/1.1
Traceparent: 00-4c87eddf8b3218ec49d77846edd1250a-4eb60664148fb191-03
..Sv!!..GET /stock?item=28 HTTP/1.1
Traceparent: 00-b658e588a9e5537a32318490a7533bc3-56282ce020ebf0a1-03
...*.Mq.GET /stock?item=148 HTTP/1.1
Traceparent: 00-f986654869132a65166ec4bd1e021aa6-575f7c814bb0936e-03
```

That is this lab's capture. There cli1 kept sending two orders every 3 seconds, so the 20 packets held four requests; with one `orders 2` you see two. The first lines are tcpdump's own, on its error output; the dots before `GET` are the bytes of the packet's start that aren't printable. In another tcpdump of the same run, 30 seconds long, all 20 `traceparent` headers ended in `-03`.

| Option | Meaning |
|---|---|
| `-i eth4` | r1's link to r2: front's requests to back cross it |
| `-A` | print each packet's payload as text: HTTP/1.1 is readable |
| `-s 0` | capture whole packets |
| `-c 20` | stop after 20 packets; `timeout 10` stops it anyway |

The header is the World Wide Web Consortium (W3C) **Trace Context** `traceparent`. Python's `urllib` writes header names with a capital letter; HTTP header names don't depend on case, and back reads it all the same.

```show
title: "traceparent, field by field"
text: "The header captured on r1's eth4, cut at its dashes."
simplifies: "The first request; the other headers are left out."
scene: {type: table, from: "trace-shop capture, Dec 25 (dispatch 20261224-191540-build-obs-tracing)"}
tables:
  "traceparent":
    columns: [field, value, meaning]
    rows:
      - ["version", "00", "the only version so far"]
      - ["trace-id", "6b6a7deff27ec1d20282ba708759a58b", "16 bytes: the whole order"]
      - ["parent-id", "679c7b4876882913", "8 bytes: front's client span"]
      - ["trace-flags", "03", "sampled (01) + random (02)"]
simulate:
  - caption: "Version 00. The W3C Recommendation defines only it, and forbids ff."
    mark: {"traceparent": {"version": muted}}
  - caption: "The trace ID, 32 hexadecimal digits: the same trace_id that front's and back's log lines for this order carry."
    mark: {"traceparent": {"trace-id": ok}}
  - caption: "The parent ID is the span ID of the span that sent the request: front's GET /stock client span. back makes it its server span's parent."
    mark: {"traceparent": {"parent-id": info}}
  - caption: "Bit 0x01, sampled: front is recording this trace, so back should too. Bit 0x02 comes from Trace Context Level 2, still a draft: the trace ID's right-most 7 bytes are random."
    mark: {"traceparent": {"trace-flags": warn}}
```

```show
title: The call to back, with its header
text: "Send orders from cli1 and watch front's requests to back cross r1's link to r2. Each carries a traceparent header."
live:
  link: r1:eth4
  filter: tcp port 8081
  label: GET /stock
  color: "#e8590c"
```

```quiz
question: "The captured request carried `Traceparent: 00-6b6a7deff27ec1d20282ba708759a58b-679c7b4876882913-03`. Which span does back make the parent of its GET /stock server span?"
choices:
  - text: "front's GET /stock client span, whose span ID is the header's parent-id, 679c7b4876882913"
    correct: true
    why: "`propagate.inject` writes the current span's context, and the current span is the client span for the call. back's `propagate.extract` reads it and takes that span as its parent."
  - text: "front's GET /order root span, since it started the trace"
    why: "The root span is the client span's parent, one level up. The header carries the span that sent the request, not the first span of the trace."
  - text: "No span: the trace ID alone joins back to the trace, and its server span becomes a second root"
    why: "Part 3's trace showed back's server span with parentSpanId 8ef47c00..., front's client span, and only GET /order with a null parent."
```

## Summary

- You built the whole path of a span: the services' code makes it, the SDK sends it, the Collector passes it on and Jaeger stores it.
- A Collector's configuration names its receivers and exporters, and a pipeline joins them. A component no pipeline names is never started.
- You turned tracing on through settings alone: the service's name, the SDK's on and off switch and the address to send to all come from environment variables, read when the service starts.
- One order became one trace of four spans, two from each service, with front's order span as the root.
- The Jaeger answer names every span's parent, so you can rebuild the order of calls from the IDs alone.
- You caught the traceparent header on the link between the routers. Its parent ID is front's client span, which is how back's span joined front's trace.
- Spans leave a service in batches, so a trace shows up a few seconds after its order.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Instrumented | Said of a service whose code creates spans | Concepts for this lab |
| SDK | The part behind the API that decides which spans to keep, batches them and sends them | Concepts for this lab |
| OTLP | The protocol the SDK sends spans in, here over HTTP to port 4318 | Concepts for this lab |
| Receiver | The part of the Collector that takes spans in | Part 1 — The Collector |
| Exporter | The part of the Collector that sends spans on, here to Jaeger | Part 1 — The Collector |
| Pipeline | What joins receivers to exporters in the Collector's configuration | Part 1 — The Collector |
| Resource | Who made the spans: the service's name and the SDK's own name and version | Part 2 — Turn the SDK on |
| Instrumentation scope | Which code made the span | Part 2 — Turn the SDK on |
| Client span, server span | The same call as the caller timed it and as the service called timed it | Part 3 — One order, one trace |
| Trace Context | The W3C standard for the header that carries the trace ID and the sender's span ID to the next service | Part 4 — The header that joins two services |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check trace-shop-instrument
```

## Security lens

- **What traces show:** every request's path through the services, how long each part took, and whatever the code puts in attributes. front puts the item number there; real services must never put passwords, tokens or personal data in a span, since anyone who can read the trace store reads them. Dapper drew the same line: because request payloads may hold data that even engineers debugging performance shouldn't see, it stored the names of remote procedure call (RPC) methods and no payloads ([Sigelman et al., 2010](https://static.googleusercontent.com/media/research.google.com/en//archive/papers/dapper-2010-1.pdf), §2.6).

  W3C Trace Context forbids personal data in its own two headers, whose only purpose is to correlate a trace ([W3C Trace Context](https://www.w3.org/TR/trace-context/), §6).
- **What they cost to protect:** in this lab OTLP crosses r1 without TLS, and Jaeger's web page has no login. A real Collector takes OTLP over TLS, and the trace store sits behind authentication, like any log store.
- **What an attacker could do:** anyone who can reach port 4318 can send spans that look like front's, and the Collector stores them. A `traceparent` header from outside can also pick the trace ID of a request; services at the edge of a network often start a new trace instead of trusting one that comes in.

## Further consideration

1. back's server span started 1.5 ms after front's client span. What happens in those 1.5 ms, on front, on the network and on back, before back's code runs?
2. front's log line carries the trace ID. What would you need to find all the log lines of one slow order across both services if it didn't?
3. A third service is added behind back, written in another language with its own OpenTelemetry SDK. What must it do for its spans to land in the same trace?

## Reference

- [OpenTelemetry languages](https://opentelemetry.io/docs/languages/): zero-code instrumentation for several languages (Introduction).
- [W3C Trace Context](https://www.w3.org/TR/trace-context/) (Recommendation, 2021): `traceparent` and its fields, §3.2; [Level 2](https://www.w3.org/TR/trace-context-2/) (draft, 2024): the random flag, §3.2.2.5.2 (Part 4).
- [OpenTelemetry trace API](https://opentelemetry.io/docs/specs/otel/trace/api/): spans, span kinds, status (Parts 2 and 3).
- [OTLP specification](https://opentelemetry.io/docs/specs/otlp/): ports 4317 and 4318, `/v1/traces` (Parts 1 and 2).
- [SDK environment variables](https://opentelemetry.io/docs/specs/otel/configuration/sdk-environment-variables/): `OTEL_SERVICE_NAME`, `OTEL_SDK_DISABLED`, the batch span processor's defaults (Part 2).
- [Collector configuration](https://opentelemetry.io/docs/collector/configuration/): receivers, exporters, pipelines (Part 1).
- [Jaeger documentation](https://www.jaegertracing.io/docs/latest/): Jaeger v2, its ports and APIs, memory storage (Part 3).
- Benjamin H. Sigelman et al., [Dapper, a Large-Scale Distributed Systems Tracing Infrastructure](https://static.googleusercontent.com/media/research.google.com/en//archive/papers/dapper-2010-1.pdf), Google Technical Report dapper-2010-1, April 2010: tracing off by default at first, §3.2 (Concepts); no payloads logged, §2.6 (Security lens).
- [W3C Trace Context](https://www.w3.org/TR/trace-context/), §6: no personal data in the trace context headers (Security lens).
