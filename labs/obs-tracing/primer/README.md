# Traces: one request, followed through every service

## Before you start

- `auto-observability-primer`: metrics, scraped by Prometheus, and what a histogram's buckets are.
- `syslog-primer`: log lines from many machines, collected in one place. Traces are the third kind of record this area uses.
- `tcp-primer` (optional): connections and round trips. A slow request is often a slow network, and a trace is how you tell.

## The big picture

A customer clicks **Order**, and the page takes two seconds. The web server's metrics say requests are slow; its logs say each one finished. Neither says *where* the two seconds went: in the web server, in the stock service it called, in the database behind that, or on the network between them. From the customer's side a congested link and a slow program look the same.

A **trace** answers that question for one request. Each service the request passes through records a **span**, a named piece of work with a start time and an end time, and every span carries the same **trace ID**. Put the spans side by side on a time line and you see the request's whole path: what called what, and how long each part took.

The services have to cooperate for that to work. When one service calls another, it passes the trace ID along, in a header of the request. That's **context propagation**, and on the web it has a standard: the World Wide Web Consortium (W3C) **Trace Context** `traceparent` header.

A trace isn't a better log or a finer metric; it is a different cut through the same events. A metric adds every request into one number per interval. A log line records one moment in one program. A trace keeps one request's moments, in every program, in the order they happened, with how long each lasted. That's why it can say *where*, and why it costs more per request than the other two, which the next lesson, `trace-reading-sampling`, deals with.

Here is the question answered once, with an order from `trace-shop-slow-hop`, where a 40 ms delay was put on the link from r1 to r2, between the two services.

```show
title: "A slow order: where did the time go?"
text: "One of 30 orders sent while r1 delayed its link to r2 by 40 ms. Step through what each view of it says."
simplifies: "One order of the 30; trace-table's own columns, in milliseconds."
scene: {type: table, from: "trace-shop capture, Dec 25: trace ab89733d... (dispatch 20261224-181641-build-obs-tracing)"}
tables:
  "order ab89733d":
    columns: [view, ms, says]
    rows:
      - ["cli1: 30 orders", "103.8", "median: slow, but where?"]
      - ["front GET /order", "95.8", "the customer's wait"]
      - ["front's call to back", "95.7", "front was waiting on back"]
      - ["back GET /stock", "6.2", "back's own work"]
      - ["between the two", "89.4", "network and connecting"]
simulate:
  - caption: "cli1's 30 orders took a median of 103.8 ms, against 13.0 ms before the delay. The customer knows it's slow, not why."
    mark: {"order ab89733d": {"cli1: 30 orders": warn}}
  - caption: "front's root span: 95.8 ms from the request arriving at front to the answer leaving it."
    mark: {"order ab89733d": {"front GET /order": info}}
  - caption: "Nearly all of it, 95.7 ms, front spent inside its client span, waiting for back's answer."
    mark: {"order ab89733d": {"front's call to back": warn}}
  - caption: "back's server span says back worked 6.2 ms. back's code isn't where the time went."
    mark: {"order ab89733d": {"back GET /stock": ok}}
  - caption: "The other 89.4 ms was between the services. The trace points at the path from front to back; trace-shop-slow-hop then finds the link with ping."
    mark: {"order ab89733d": {"between the two": bad}}
```

This lesson has nothing to run. Its examples come from the shop in `trace-shop`: two small Python services, `front` and `back`, instrumented with the OpenTelemetry Software Development Kit (SDK), sending spans through the OpenTelemetry Collector to Jaeger.

```mermaid
flowchart LR
  U["customer"] -->|"GET /order"| F["front<br/>span: GET /order"]
  F -->|"GET /stock<br/>traceparent: 00-6b6a...-679c...-03"| B["back<br/>span: GET /stock"]
  F -.->|"spans"| C["Collector"]
  B -.->|"spans"| C
  C -.-> J["trace store<br/>(Jaeger)"]
  J --> W["one trace:<br/>4 spans, 2 services"]
```

### Concepts for this lesson

- **Span.** One named, timed piece of work in one service: `GET /order` on front, 7.5 milliseconds.
- **Trace.** Every span of one request, joined by their shared trace ID.
- **Parent and child.** A span started inside another is its child; the span that has no parent is the trace's **root**.
- **Span context.** What identifies a span to others: its trace ID, its own span ID, and a few flags.
- **Context propagation.** Passing the span context from one service to the next, inside the request.
- **Instrumentation.** The code that creates spans: written by hand, or added by a library for a web framework.
- **Signal.** OpenTelemetry's word for one kind of record: traces, metrics or logs.
- **Collector.** A program that receives signals, processes them and sends them on to where they're stored.

```quiz
question: "In order `ab89733d`, front's root span lasted 95.8 ms and back's server span 6.2 ms. What can you say from those two spans alone?"
choices:
  - text: "back's code is slow and needs looking at"
    why: "back's own span says it worked 6.2 ms. That is the part of the wait back can account for, and it's small."
  - text: "Most of the time was spent outside back's code, between front's call and back's span"
    correct: true
    why: "front waited 95.7 ms for back, and back's code ran 6.2 ms of it. The rest happened before back's code started or after it finished: on the network, or connecting."
  - text: "front's own code is slow"
    why: "front's root span is only 0.1 ms longer than its call to back, so front's own work outside the call was tiny."
  - text: "The trace is broken, because the times don't add up"
    why: "A client span is meant to be longer than the server span it caused: the difference is the time between the programs, and it is what you look for."
```

## Spans: the unit of a trace

OpenTelemetry's trace specification lists what a span holds ([trace API](https://opentelemetry.io/docs/specs/otel/trace/api/), "Span"): a **name**; its **span context**; a **parent**, or none; a **kind**; a **start** and an **end** timestamp; **attributes**, key-value pairs about the work; **events**, timestamped notes inside the span; **links** to spans of other traces; and a **status**.

Think of a span as one line in a project's time sheet: who did it, what it was, when they started and stopped. A trace is the whole time sheet for one job.

Here is one of the shop's orders, as Jaeger returned it in a capture of `trace-shop`: four spans, two from each service.

| Span | Service | Kind | Parent | Duration |
|---|---|---|---|---|
| `GET /order` | front | server | (none: the root) | 7.5 ms |
| `GET /stock` | front | client | `GET /order` | 7.3 ms |
| `GET /stock` | back | server | front's `GET /stock` | 5.0 ms |
| `reserve stock` | back | internal | back's `GET /stock` | 4.9 ms |

Read it from the top. front spent 7.5 milliseconds answering, almost all of it waiting for its call to back (7.3 ms). back, for its part, says it spent only 5.0 ms on the request, 4.9 of them looking the item up. So about 2.3 ms of front's wait wasn't spent in back's code at all. That gap is time between the two services: the network, connecting, and the servers' own request handling. Finding gaps like that is most of what traces are for.

```show
title: "One order, four spans"
text: "The order of the table above on a time line. Each column is 1 millisecond."
simplifies: "Times rounded to the column; exact durations in the captions."
scene:
  type: lanes
  from: "trace-shop capture, Dec 25: trace 9db38b62... (dispatch 20261224-181641-build-obs-tracing)"
  lanes: [{fo: "front GET /order"}, {fc: "front GET /stock"}, {bs: "back GET /stock"}, {br: "back reserve"}]
  slots: [{t0: "0"}, {t1: "1"}, {t2: "2"}, {t3: "3"}, {t4: "4"}, {t5: "5"}, {t6: "6"}, {t7: "7 ms"}]
  items:
    - {id: order, lane: fo, at: t0, span: 8, text: "7.5 ms"}
    - {id: call, lane: fc, at: t0, span: 8, text: "7.3 ms", hidden: true}
    - {id: srv, lane: bs, at: t2, span: 5, text: "5.0 ms", hidden: true}
    - {id: work, lane: br, at: t2, span: 5, text: "4.9 ms", hidden: true}
simulate:
  - caption: "The root span: front's answer to the customer, from the request arriving to the answer leaving. 7.5 ms."
    mark: {order: info}
  - caption: "Its child: front's call to back, as front timed it, from before it connected to when it had the answer. 7.3 ms."
    add: [call]
  - caption: "back's own server span starts 1.5 ms into the call and lasts 5.0 ms. back can't see the time before its code ran."
    add: [srv]
    mark: {srv: ok}
  - caption: "back's lookup is 4.9 of its 5.0 ms. The rest of front's 7.3 ms wait, about 2.3 ms, was outside back's code."
    add: [work]
    mark: {call: warn}
```

### Span kinds

A span's **kind** says what role the work plays across a boundary ([trace API](https://opentelemetry.io/docs/specs/otel/trace/api/), "SpanKind"):

| Kind | What it is |
|---|---|
| `SERVER` | handling a request from another program, while that program waits for the answer |
| `CLIENT` | a request to another program, while this one waits for the answer |
| `PRODUCER` | sending a message or job that something else will handle later, often after this span has ended |
| `CONSUMER` | handling a message or job a producer sent, without the producer waiting |
| `INTERNAL` | work that doesn't cross to another program: the default |

The pairs matter. A `CLIENT` span on one side and the `SERVER` span it caused on the other are two measurements of the same call, from its two ends. Their difference is the time the call spent between the programs. `trace-shop-slow-hop` is built on exactly that.

### Status

A span's status is `Unset` (the default), `Ok` or `Error`. The specification says instrumentation libraries should leave it `Unset` unless told otherwise; `Ok` is for a developer or operator who has checked that the work succeeded ([trace API](https://opentelemetry.io/docs/specs/otel/trace/api/), "Set Status"). In the shop, back sets `Error` on the one lookup in twenty that fails in `trace-shop-sampling`, and front sets `Error` on its own spans when back fails.

### Names, attributes, events and links

A span's **name** is meant to be the same for every request of one kind. The specification asks for "the most general string" that identifies a class of spans, and gives `get_account/{accountId}` as a good name where `get_account/42` is too specific ([trace API](https://opentelemetry.io/docs/specs/otel/trace/api/), "Span"). The shop follows it: every order is `GET /order`, and the item number goes into an attribute, `shop.item`. A general name is what lets a trace store group spans, compare their durations and draw which service calls which. A name with an ID in it gives every request a group of its own, and nothing can be compared.

**Attributes** describe the work as a whole: the HTTP method, the response code, the item. **Events** are timestamped notes inside a span. OpenTelemetry's rule of thumb: if the moment something happened matters, make it an event; if it doesn't, make it an attribute ([traces](https://opentelemetry.io/docs/concepts/signals/traces/), "Span Events"). An exception is recorded as an event: front calls `record_exception` on its client span when it can't reach back at all.

**Links** point from a span to a span in the same or another trace ([trace.proto](https://github.com/open-telemetry/opentelemetry-proto/blob/main/opentelemetry/proto/trace/v1/trace.proto), `Span.links`). They're for work that follows from other work without being its child: a job started later by a request that has long since ended. The shop's spans have none; every one of its calls is a plain parent and child.

<details class="deeper"><summary>Going deeper: span kinds and status as numbers, and the one-purpose rule</summary>

**On the wire, kinds and status are numbers.** OTLP's message definitions number the kinds `SPAN_KIND_UNSPECIFIED` 0, `INTERNAL` 1, `SERVER` 2, `CLIENT` 3, `PRODUCER` 4 and `CONSUMER` 5, and the status codes `UNSET` 0, `OK` 1 and `ERROR` 2 ([trace.proto](https://github.com/open-telemetry/opentelemetry-proto/blob/main/opentelemetry/proto/trace/v1/trace.proto)). So when the lab's capture lists one order's spans from Jaeger, it reads `reserve stock` kind 1, back's `GET /stock` kind 2, front's `GET /stock` kind 3 and `GET /order` kind 2: internal, server, client, server. In `trace-shop-sampling`'s capture, a failed order's back server span carries `"status":{"message":"stock lookup failed","code":2}`, and its `reserve stock` span shows `"status":{}`. The JSON leaves a field out when it holds its default, so `{}` is `Unset`.

**One span, one purpose.** The trace API says a single span should not serve more than one purpose, and gives the example that a server span should not describe an outgoing call ([trace API](https://opentelemetry.io/docs/specs/otel/trace/api/), "SpanKind"). That's why front makes a `CLIENT` span inside its `SERVER` span instead of timing the call on the server span: the two measure different things, and the gap between them is front's own work. A `CLIENT` span may have a child that is also a `CLIENT` span (same section).

**Producers and consumers.** For messaging, a `PRODUCER` span describes starting or scheduling an operation, and its `CONSUMER` span handles it, without the producer waiting for the outcome. Tracing individual messages needs a new `PRODUCER` span per message (same section). A span has one parent at most (OTLP has a single `parentSpanId`), so a consumer that handles a batch of messages from many producers can't make them all its parent; a link is how a span points at more spans than that one.

</details>

```quiz
question: "back's `GET /stock` server span starts 1.5 ms after front's `GET /stock` client span. Why doesn't back's span cover that 1.5 ms?"
choices:
  - text: "back's clock is 1.5 ms behind front's"
    why: "A clock difference would shift the span, but there's no need for one: the client span is meant to start first, before anything has reached back."
  - text: "back's span starts only when its code starts handling the request; connecting and sending happen before that"
    correct: true
    why: "front's client span starts before front connects. The connection, the request crossing the network and back's server reading it all come before back's handler runs and starts its span."
  - text: "back's sampler started recording late"
    why: "The sampler decides once, when the span is created; it doesn't delay the span's start time."
```

```quiz
question: "A web service puts each order into a queue, and a worker takes it off and handles it a minute later. Which span kinds fit the two sides?"
choices:
  - text: "`CLIENT` on the web service, `SERVER` on the worker"
    why: "`CLIENT` and `SERVER` are for a call whose caller waits for the answer. The web service doesn't wait a minute for the worker."
  - text: "`PRODUCER` on the web service, `CONSUMER` on the worker"
    correct: true
    why: "The web service starts work that something else does later, and the worker handles it without the producer waiting: deferred work, which is what these two kinds describe."
  - text: "`INTERNAL` on both, since no request crosses the network"
    why: "The queue is another program, and the work does cross to another process. `INTERNAL` is for work that stays inside one program."
```

## Context propagation: how a trace crosses the network

back's span names front's client span as its parent. back had no way to know that ID except that front told it, inside the request. A **propagator** writes the current span context into the outgoing request's headers, and on the other side reads it back out. OpenTelemetry's default propagators are `tracecontext,baggage` (the `OTEL_PROPAGATORS` default in the [SDK environment variables](https://opentelemetry.io/docs/specs/otel/configuration/sdk-environment-variables/)): the W3C Trace Context headers, and W3C Baggage for other key-value pairs that travel with a request.

In code it's two calls. front's `GET /stock` call:

```python
headers = {}
propagate.inject(headers)    # writes traceparent from the current span
req = urllib.request.Request(f"{BACK}/stock?item={item}", headers=headers)
```

and back, receiving it:

```python
parent = propagate.extract(self.headers)    # reads traceparent
with tracer.start_as_current_span("GET /stock", context=parent, kind=SpanKind.SERVER):
```

If either side leaves its line out, both services still record spans, but in two separate traces that nothing joins. That is the most common way a trace breaks, and `trace-troubleshooting` has a ticket for it.

### traceparent, field by field

The header front sent, captured on the link between the two routers in `trace-shop-instrument` (one line of tcpdump's output):

```text
Traceparent: 00-6b6a7deff27ec1d20282ba708759a58b-679c7b4876882913-03
```

Four fields, in lowercase hexadecimal, separated by dashes ([W3C Trace Context](https://www.w3.org/TR/trace-context/), §3.2.2):

| Field | Size | Here | Meaning |
|---|---|---|---|
| version | 1 byte, 2 digits | `00` | the version this Recommendation defines; `ff` is forbidden |
| trace-id | 16 bytes, 32 digits | `6b6a7def...59a58b` | the whole trace; all zeros is invalid, and a receiver then ignores the header |
| parent-id | 8 bytes, 16 digits | `679c7b4876882913` | the sender's span: here front's `GET /stock` client span; all zeros is invalid |
| trace-flags | 1 byte, 2 digits | `03` | bit 0x01, sampled; bit 0x02, random (below) |

The **sampled** flag (0x01) says the caller may have recorded this trace; the specification calls it a recommendation, not a guarantee (§3.2.2.5.1). It's how a sampling decision made at the first service reaches every service after it, which the next lesson, `trace-reading-sampling`, builds on.

The **random** flag (0x02) is from [Trace Context Level 2](https://www.w3.org/TR/trace-context-2/) (§3.2.2.5.2), a Candidate Recommendation Draft of March 2024, not yet a Recommendation: when set, at least the right-most 7 bytes of the trace ID are random. In a capture of `trace-shop-instrument`, with the Python SDK 1.46.2, all 20 `traceparent` headers caught in 30 seconds had it set (flags `03`). A sampler can then decide on the trace ID's bits alone and know every service decides alike.

A second header, `tracestate`, carries vendors' own key-value pairs, at most 32 of them (§3.3.1.1). The shop sends none.

**Every hop writes its own parent-id.** The header isn't passed along unchanged. When back calls a third service, its `traceparent` keeps the trace ID but carries back's own span ID as the parent-id: the Recommendation says the parent-id "MUST be set to a value representing the ID of the current operation", and that apart from that only the sampled flag may change, or the whole trace restart (§3.4, §4.3). So the header always names the span that made the call, and each service can only ever link itself to the one before it. The trace's shape is built from those one-step links when the store puts the spans together.

<details class="deeper"><summary>Going deeper: how a receiver reads traceparent, and when it starts over</summary>

The Recommendation is strict about what a receiver accepts ([W3C Trace Context](https://www.w3.org/TR/trace-context/)):

- **Versions.** Version `ff` is forbidden (§3.2.2.1). A version higher than `00` is read with the `00` layout, as long as the header is at least 55 characters, the length of a version 00 header: 2 + 1 + 32 + 1 + 16 + 1 + 2. A shorter one means the trace restarts (§3.2.4). That rule lets a future version add fields at the end without breaking today's receivers.
- **Bad IDs.** A trace ID or parent-id of all zeros is invalid, and the receiver must ignore the header (§3.2.2.3, §3.2.2.4). It then starts a new trace with a new `traceparent` and drops `tracestate` (§4.3). OTLP agrees: an ID of all zeros, or of the wrong length, is invalid ([trace.proto](https://github.com/open-telemetry/opentelemetry-proto/blob/main/opentelemetry/proto/trace/v1/trace.proto)).
- **Unknown flags.** Version 00 defines only the sampled bit. The other bits are reserved, vendors must set them to zero, and a receiver clears flags it doesn't know before sending on (§3.2.2.5, §4.3). Level 2 gives bit 0x02 its meaning, random.
- **Restarting on purpose.** A service at the edge of a secure network may throw away an incoming trace ID and start a new trace, so outside callers can't see or steer what's inside; it should then clean up `tracestate` too (§3.4). The specification asks vendors to keep such restarts few (§6.1). A trace that enters a company through such a gateway shows up as two traces, joined by nothing.
- **tracestate's size.** Receivers should pass on at least 512 characters of `tracestate`. When they must cut, they drop whole entries, first any over 128 characters, then from the end (§3.3.1.5).

**Where the random flag comes from.** OpenTelemetry's SDK specification says that for a root span the SDK should set the random flag when its generated trace IDs meet the W3C randomness requirement ([trace SDK](https://opentelemetry.io/docs/specs/otel/trace/sdk/), "IdGenerator randomness"). That's why the shop's headers read `03` and not `01`: front's SDK made the trace ID and promises its right-most 7 bytes are random.

</details>

<details class="deeper"><summary>Going deeper: baggage, and how it differs from attributes</summary>

The second default propagator, `baggage`, carries a different thing: key-value pairs of your own, such as a customer tier or a test run's name, that every service downstream can read. The header is `baggage`, a comma-separated list of `key=value` members, each with optional `;` properties ([W3C Baggage](https://www.w3.org/TR/baggage/), §3). A platform must pass on all members as long as there are at most 64 and they total at most 8,192 bytes; beyond that it may drop whole members, never part of one (§3.3.2). The document is a Candidate Recommendation Snapshot of 30 May 2024, not yet a Recommendation.

Baggage and attributes look alike but do different jobs ([Baggage](https://opentelemetry.io/docs/concepts/signals/baggage/)):

| | Baggage | Attribute |
|---|---|---|
| lives in | the request's context, sent on every call | one span, metric point or log record |
| who sees it | every service and proxy downstream that reads headers | whoever reads the trace store |
| reaches the store | only if a service copies it into an attribute | always, with its span |

OpenTelemetry doesn't copy baggage into spans by itself; some languages have a Baggage Span Processor that does. The same page warns that any service or proxy that receives the headers can read them, and that downstream services may pass them on to third parties. So nothing confidential goes into baggage, and a service that copies it into attributes should copy only the keys it expects, or callers can write whatever they like into its telemetry. The shop sets no baggage, so there is nothing for that header to carry.

</details>

```quiz
question: "back receives a request with `traceparent: 00-6e56...c1d8-fcd1f972bc38eff6-02`. What does the last field tell it?"
choices:
  - text: "The trace failed at front"
    why: "The header carries no status. A failure is on the span, in the trace store, not in the flags."
  - text: "front didn't sample this trace, and the trace ID's right-most 7 bytes are random"
    correct: true
    why: "02 is the random bit (0x02) without the sampled bit (0x01). A parent-based sampler in back follows the clear sampled bit and records nothing."
  - text: "It's version 2 of the header"
    why: "The version is the first field, `00`. The last field is the flags byte."
  - text: "The header is invalid and back must start a new trace"
    why: "Only an all-zero trace ID or parent-id, or a malformed header, makes it invalid. Flags 02 is a valid value."
```

```quiz
question: "back calls a third service, `stock-db`, while handling front's request. What does back's outgoing `traceparent` carry?"
choices:
  - text: "front's header, passed on unchanged"
    why: "The parent-id must name the current operation, so back can't forward front's span ID: `stock-db` would claim front's client span as its parent."
  - text: "The same trace ID, with back's own span as the parent-id"
    correct: true
    why: "The trace ID ties every span to the one request; the parent-id is rewritten at each hop to the span that makes the call, here back's."
  - text: "A new trace ID, since it's a new call"
    why: "A new trace ID would split the request into two traces. Only a deliberate restart, at the edge of a secure network, does that."
```

```show
title: "The traceparent header, front to back"
text: "Step through what front writes into its request to back, and what back does with each field."
simplifies: "One request; the Python code's own header handling is left out."
scene:
  type: ladder
  from: "trace-shop capture, Dec 25 (dispatch 20261224-191540-build-obs-tracing)"
  parties: [{front: "front.py"}, {back: "back.py"}]
simulate:
  - caption: "front's CLIENT span starts. propagate.inject writes its context into the request's headers."
    mark: {front: "span 679c7b48"}
  - caption: "The request crosses the network with the header. 00 is the version, then the trace ID, front's span ID, and the flags 03."
    send: [{from: front, to: back, label: "GET /stock + traceparent", pdu: {proto: HTTP GET, traceparent: "00-6b6a7def...-679c7b4876882913-03"}, new: [traceparent]}]
  - caption: "back's propagate.extract reads it: same trace ID, parent 679c7b48, sampled. back's SERVER span joins front's trace as a child of that span."
    mark: {back: "joined"}
  - caption: "back answers. The answer carries no trace header: back's spans reach the trace store on their own, through the Collector."
    send: [{from: back, to: front, label: "200 OK"}]
```

## The OpenTelemetry data model

OpenTelemetry is an open-source project that defines how programs record three **signals**, traces, metrics and logs, and one protocol to send them, the OpenTelemetry Protocol (OTLP). It has an Application Programming Interface (API) and an SDK for each of many languages, and the Collector. The point of one model: a span from a Python service and one from a Java service land in the same trace, in the same store, and the store doesn't care which SDK made them.

Every span arrives wrapped in two layers that say where it came from:

- **Resource**: the thing that produced the spans, as attributes. Every span from front carries `service.name: front`, plus `service.instance.id` (a random identifier per process) and the SDK's name, language and version.
- **Instrumentation scope**: which code inside it made the span; in front, the tracer named `shop.front`.

So OTLP doesn't send a flat list of spans. It sends `resourceSpans`, one per resource; inside each, `scopeSpans`, one per scope; inside each, the spans. Here is back's part of what Jaeger returned for the order above, laid out on several lines and cut down where `...` stands (back's `reserve stock` span and three of the resource's attributes are left out):

```text
{"resource":{"attributes":[...,{"key":"service.name","value":{"stringValue":"back"}},...,
                           {"key":"telemetry.sdk.version","value":{"stringValue":"1.46.2"}}]},
 "scopeSpans":[{"scope":{"name":"shop.back"},
   "spans":[...,{"traceId":"9db38b6264d4191ff7f0f32cbe6ce8eb","spanId":"35ec045c0a704231",
                 "parentSpanId":"8ef47c0092efcfb9","flags":768,"name":"GET /stock","kind":2,
                 "startTimeUnixNano":"1798167483999115994","endTimeUnixNano":"1798167484004121744",
                 "attributes":[{"key":"http.response.status_code","value":{"intValue":"200"}}],
                 "status":{}}]}]}
```

```show
title: "One span in OTLP, field by field"
text: "back's GET /stock server span, as Jaeger's API returned it in OTLP's JSON form."
simplifies: "The resource's other attributes and the span's empty events and links are left out."
scene: {type: table, from: "trace-shop capture, Dec 25: trace 9db38b62... (dispatch 20261224-181641-build-obs-tracing)"}
tables:
  "back's GET /stock span":
    columns: [field, value, meaning]
    rows:
      - ["resource", "service.name: back", "who made it"]
      - ["scope", "shop.back", "which tracer in back"]
      - ["traceId", "9db38b62...e8eb", "the order's trace"]
      - ["parentSpanId", "8ef47c00...", "front's client span"]
      - ["kind", "2", "SERVER"]
      - ["start, end", "...999115994, ...004121744", "5.01 ms apart"]
      - ["flags", "768", "0x300: parent is remote"]
      - ["status", "{}", "Unset"]
simulate:
  - caption: "The resource and scope come once for all spans of that service and tracer: OTLP doesn't repeat them per span."
    mark: {"back's GET /stock span": {"resource": info, "scope": info}}
  - caption: "The IDs tie it into the trace: the order's trace ID, and front's client span as its parent."
    mark: {"back's GET /stock span": {"traceId": ok, "parentSpanId": ok}}
  - caption: "Times are nanoseconds since 1970, as strings in JSON. The difference is the span's duration."
    mark: {"back's GET /stock span": {"start, end": info}}
  - caption: "In OTLP's flags, bits 8 and 9 say whether the parent is known to be remote: 768 is both set, its parent is in another process. front's own spans had 256: known, not remote."
    mark: {"back's GET /stock span": {"flags": warn}}
  - caption: "Status Unset: back's code didn't mark this one. A failed lookup sets Error."
    mark: {"back's GET /stock span": {"status": muted}}
```

The `flags` field's meaning is in OTLP's own message definitions: its low 8 bits are the W3C trace flags, bits 8 and 9 say whether the parent is remote ([trace.proto](https://github.com/open-telemetry/opentelemetry-proto/blob/main/opentelemetry/proto/trace/v1/trace.proto), `Span.flags`). Attribute names such as `http.response.status_code` come from OpenTelemetry's **semantic conventions**, a shared list of names, so every service calls the same thing the same way.

Metrics and logs follow the same pattern: a resource, a scope, then the records. A metric point can carry an **exemplar**, a trace ID and span ID attached to one measurement, and a log record can carry the trace ID and span ID of the span it was written in. Those are the joins between the three signals, and `trace-reading-sampling` and `trace-shop-exemplars` use them.

Two details of the JSON trip people up when they read it by hand ([OTLP specification](https://opentelemetry.io/docs/specs/otlp/), "JSON Protobuf Encoding"). The IDs are hexadecimal strings, not the base64 that Protocol Buffers' JSON form would otherwise use, so they are the same digits as in `traceparent` and a trace ID from a log line can be pasted straight into a query. And 64-bit integers, the nanosecond times among them, are written as decimal strings. A JavaScript-style number holds integers exactly only up to 2⁵³, about 9 × 10¹⁵, and today's times in nanoseconds are near 1.8 × 10¹⁸: subtract them as integers, or the last digits of a span's duration go wrong.

```quiz
question: "In the capture, front's two spans have `flags` 256 and back's `GET /stock` server span has 768. What does that difference say?"
choices:
  - text: "back's server span was sampled and front's weren't"
    why: "The sampled bit is in the low 8 bits, the W3C trace flags. All of these spans were exported, so all were sampled; the difference is in bits 8 and 9."
  - text: "back's server span's parent is in another process; front's spans' parents are in front"
    correct: true
    why: "Bit 8 (256) says the remote-or-not is known; bit 9 (512) says the parent is remote. 768 is both: back's span's parent, front's client span, came in over the network."
  - text: "768 marks an error"
    why: "Errors are in the span's `status`, not its flags. This span's status is `{}`, Unset."
```

```quiz
question: "You have one span's JSON from Jaeger and want to know which service made it. Where do you look?"
choices:
  - text: "In the span's `name`"
    why: "The name says what the work was, `GET /stock`, and both services have a span of that name."
  - text: "In the `resource` attributes around it, `service.name`"
    correct: true
    why: "The resource describes the program that made the spans, once for all of them, and `service.name` is the attribute that names it."
  - text: "In the `scope`"
    why: "The scope names the tracer inside the program, `shop.back`. It often hints at the service, but the resource is the defined place."
```

## From the service to the store: OTLP and the Collector

A span ends inside the service's process. Getting it to a store is the SDK's job, and it is careful not to slow the service down: its **batch span processor** collects ended spans and sends them in the background, at most every 5,000 milliseconds or when 512 are waiting (the `OTEL_BSP_SCHEDULE_DELAY` and `OTEL_BSP_MAX_EXPORT_BATCH_SIZE` defaults, [SDK environment variables](https://opentelemetry.io/docs/specs/otel/configuration/sdk-environment-variables/)). Its queue holds at most 2,048 spans (`OTEL_BSP_MAX_QUEUE_SIZE`).

OTLP runs over gRPC Remote Procedure Calls (gRPC) on port 4317, or over the Hypertext Transfer Protocol (HTTP) on port 4318, where spans go to the path `/v1/traces` ([OTLP specification](https://opentelemetry.io/docs/specs/otlp/)). Over HTTP the body is Protocol Buffers, or the same messages as JavaScript Object Notation (JSON).

The SDK could send straight to the store, but most deployments put an **OpenTelemetry Collector** in between ([Collector configuration](https://opentelemetry.io/docs/collector/configuration/)). It is built from four kinds of component, joined into **pipelines**:

| Component | What it does | In `trace-shop` |
|---|---|---|
| receiver | takes signals in, pushed to it or pulled by it | `otlp` on port 4318 |
| processor | changes, filters or samples them on the way | `tail_sampling`, in `trace-shop-sampling` |
| exporter | sends them on | `otlp_grpc` to Jaeger |
| extension | capabilities beside the pipelines, such as a health check | none |

Why bother with a middle step? The services only need to know one address. The Collector can send the same spans to two stores, change attributes in one place, and make sampling decisions that need the whole trace, which no single service has. And it can be updated without touching the services.

```show
title: "A span's way from the code to the store"
text: "Step through where back's spans go after they end, with one order's numbers from a capture of the lab."
simplifies: "One order's spans; with more orders, each batch carries many."
scene:
  type: ladder
  from: "trace-shop capture, Dec 25: orders 1 (dispatch 20261224-181641-build-obs-tracing)"
  parties: [{sdk: "back's SDK"}, {col: "Collector"}, {jae: "Jaeger"}]
simulate:
  - caption: "back's two spans of the order end. The batch span processor puts them in its queue and back's code goes on at once."
    mark: {sdk: "queued"}
  - caption: "Up to 5 seconds later, the batch goes out: OTLP/HTTP, a POST to obs:4318/v1/traces, Protocol Buffers in the body."
    send: [{from: sdk, to: col, label: "POST /v1/traces", pdu: {proto: OTLP/HTTP, body: "resourceSpans: back, its spans"}, new: [body]}]
  - caption: "The Collector's otlp receiver accepts it and its pipeline hands it to the exporter. In the capture, one order sent before any other span left otelcol_receiver_accepted_spans at 4: back's 2 spans and front's 2."
    mark: {col: "accepted 4"}
  - caption: "The otlp_grpc exporter sends it to Jaeger's own OTLP receiver, over gRPC."
    send: [{from: col, to: jae, label: "OTLP/gRPC Export"}]
  - caption: "Jaeger keeps it, here in memory, and its query service can now return the whole trace once front's spans arrive too."
    mark: {jae: "stored"}
```

This delay is why the labs wait before they look. In the capture above, the Collector's counter didn't exist yet a moment after the services started, and read 4 when the lab looked again 8 seconds after the order. A trace that isn't in Jaeger a second after the request was made is usually still in an SDK's queue, not lost.

When the Collector can't take a batch, OTLP says what happens next ([OTLP specification](https://opentelemetry.io/docs/specs/otlp/)). An overloaded server answers HTTP 429 Too Many Requests or 503 Service Unavailable, and the client retries, after the `Retry-After` time if the server gave one, or with exponential backoff if not. A few other codes are retryable too (408, 502, 504); every other error is not, and the batch is given up. A server that took only part of a batch answers 200 with a `partial_success` count of what it rejected, and the client must not resend it.

<details class="deeper"><summary>Going deeper: the batch span processor's queue, and what it drops</summary>

The SDK's batch span processor has four settings, each with an environment variable and a default ([SDK environment variables](https://opentelemetry.io/docs/specs/otel/configuration/sdk-environment-variables/)):

| Variable | Default | Meaning |
|---|---|---|
| `OTEL_BSP_SCHEDULE_DELAY` | 5000 ms | the longest time between two exports |
| `OTEL_BSP_MAX_EXPORT_BATCH_SIZE` | 512 | the most spans in one export; a full batch goes at once |
| `OTEL_BSP_MAX_QUEUE_SIZE` | 2048 | the most ended spans waiting |
| `OTEL_BSP_EXPORT_TIMEOUT` | 30000 ms | how long one export may run before it is cancelled |

The SDK specification says plainly what happens when the queue is full: "After the size is reached, spans are dropped" ([trace SDK](https://opentelemetry.io/docs/specs/otel/trace/sdk/), "Batching processor"). The service itself goes on; it's the telemetry that gives way. That is a deliberate choice: a tracing system that could stall a service when its store was down would turn a monitoring outage into a customer outage.

When does the queue fill? Not in normal running: a batch of 512 goes out as soon as it is ready, so the queue only grows while exports can't keep up. If the Collector is down, each export can take up to the 30-second timeout, and spans pile up behind it. front makes two spans per order, so 2,048 spans is 1,024 orders' worth; at the lab's background rate of about 5 orders a second that's a few minutes, and on a busy service it can be well under a second.

</details>

### Jaeger

Jaeger is the trace store in this module: open source (Apache-2.0), and since version 2 (released November 2024) built on the OpenTelemetry Collector's own framework ([Jaeger documentation](https://www.jaegertracing.io/docs/latest/), "About"). So Jaeger's configuration file looks like a Collector's: receivers, exporters, a pipeline, plus a storage and a query service as extensions. Its web page and its HTTP API, `/api/v3/`, are on port 16686 ([Jaeger APIs](https://www.jaegertracing.io/docs/latest/architecture/apis/)). The labs keep traces in memory, which its documentation says is not for production: everything is lost when the process exits.

Grafana Tempo is another open-source trace store, under the AGPL-3.0, and commercial back ends take OTLP too. Because the services speak OTLP to a Collector, changing the store means changing the Collector's exporter, not the services.

```quiz
question: "In `trace-shop-instrument` you send one order and query Jaeger for its trace at once. It isn't there. What is the likeliest reason?"
choices:
  - text: "The sampler dropped it"
    why: "In that step nothing sets `OTEL_TRACES_SAMPLER`, so the default `parentbased_always_on` records every root span."
  - text: "The spans are still waiting in the SDKs' batch queues"
    correct: true
    why: "The batch span processor sends at most every 5 seconds or when 512 spans wait. One order makes 4 spans, so they go out on the timer; wait a few seconds and look again."
  - text: "The Collector refused the batch"
    why: "Possible, but nothing points to it. A refusal shows in the Collector's counters and log; a delay of a few seconds is normal and expected."
```

```quiz
question: "A team sends its spans to a Collector and wants them in two trace stores for a month while it compares them. What changes?"
choices:
  - text: "Every service gets a second exporter"
    why: "That would work, but it's the work the Collector saves: the services only know the Collector's address."
  - text: "The Collector's pipeline gets a second exporter"
    correct: true
    why: "A pipeline can list several exporters, and each gets every span. The services don't change at all."
  - text: "Nothing: the stores share data between them"
    why: "Two independent stores don't copy each other's spans; each keeps what it is sent."
```

## What a trace answers, and what it doesn't

| Question | Can a trace answer it? |
|---|---|
| Where did this slow request spend its time? | Yes: span by span, across services |
| Is the time in a service's code or between services? | Yes: a client span against its server span |
| Which link between them is slow? | No: a trace sees services, not routers. It narrows the search to two hosts; ping and the routers' own counters do the rest |
| How many requests per second, and what share failed? | Better from metrics: a trace store often holds only a sample |
| What did the code write while handling it? | From logs, if each log line carries the trace ID |
| Did the request go through a service that isn't instrumented? | No: it shows only as a gap in its caller's client span |

```show
title: "Which record answers which question"
text: "The same slow order, seen through each signal."
simplifies: "Typical uses; each signal can be stretched to do more."
scene: {type: table, from: "trace-shop capture, Dec 25: trace 1f166053... (dispatch 20261224-181641-build-obs-tracing)"}
tables:
  "a slow order":
    columns: [signal, tells you, misses]
    rows:
      - ["metric", "how many are slow, since when", "which order, where"]
      - ["trace", "where one order's time went", "orders it didn't keep"]
      - ["log line", "what the code did and said", "timing across services"]
simulate:
  - caption: "A histogram of order times says the share of slow orders went up: in the capture, from 03:39:49, when a delay went on. It counts every order, cheaply, but keeps no single one."
    mark: {"a slow order": {"metric": info}}
  - caption: "A trace says one slow order spent 307 ms in front's call to back and 4.5 ms in back: the time was between them."
    mark: {"a slow order": {"trace": ok}}
  - caption: "The trace ID in each log line finds what both services wrote about that order."
    mark: {"a slow order": {"log line": info}}
  - caption: "An exemplar is a trace ID stored with a metric's measurement: it lets you go from the graph straight to one of the slow orders."
    mark: {"a slow order": {"metric": ok, "trace": ok}}
```

The three signals work best in that order. The metric tells you there's a problem and since when, for every request, at a cost that doesn't grow with traffic. A trace of one affected request tells you which service, or which gap between services, the time is in. The log lines of that request tell you what the code itself saw. Each step narrows the search, and each carries an ID, the trace ID, that leads to the next.

```quiz
question: "A trace shows front's client span at 300 ms and back's server span at 5 ms, on every slow order. What's the next step?"
choices:
  - text: "Add more spans inside back's code"
    why: "back already says its work took 5 ms. More detail inside back would only split those 5 ms finer."
  - text: "Look at the path between front and back: ping each hop, read the routers' interface counters"
    correct: true
    why: "The trace has narrowed the time to between two hosts, but it sees services, not links. Tools that see the network take it from there, as in `trace-shop-slow-hop`."
  - text: "Read the error rate on front's metrics"
    why: "The orders are slow, not failing. And a metric over all orders can't say where one order's time went."
```

## Check your understanding

1. A client span lasts 120 ms; the server span it caused lasts 15 ms. What took the other 105 ms, and how would you find out which part?
2. Service A calls service B, but in the trace store A's spans and B's spans are in two different traces. What is the most likely cause, and where would you look first?
3. A `traceparent` header arrives with a trace ID of all zeros. What does the receiving service do with it, by the specification?
4. Why does OTLP send a span's `service.name` once per batch instead of once per span, and where would you find it in the JSON?
5. A team wants to change from one trace store to another. What do they have to change if their services send OTLP to a Collector, and what if each service sends straight to the store?

## Where you'll see this

- `trace-reading-sampling`: head and tail sampling, the sampled flag across services, and exemplars from a histogram to a trace.
- `trace-shop-instrument`: the shop's SDK turned on, the Collector and Jaeger, one order as a trace, and `traceparent` captured on the wire.
- `trace-shop-slow-hop`: a delayed link found by comparing front's client span with back's server span.
- `trace-shop-sampling`: a 10% head sampler against the Collector's tail sampler.
- `trace-shop-exemplars`: a burn-rate alert, an exemplar's trace and its log lines.
- `trace-troubleshooting`: spans that don't arrive, traces that break in two, a pipeline that keeps nothing.

## Implementation notes

- PYITE's `pyite/otel` image holds the OpenTelemetry Python SDK 1.46.2 and its OTLP/HTTP exporter, the Collector's `otelcol-k8s` build 0.167.0, and Jaeger 2.23.0 (`docs/THIRD_PARTY.md`). The shop's services are short Python programs (front.py 84 lines, back.py 48), using only the standard library's HTTP server besides the SDK, so every span they make is visible in their code.
- The services create their spans by hand. Real services usually add an instrumentation library for their web framework, which makes the server and client spans and propagates the context without code of your own; the spans look the same in the store.
- Python's `urllib` writes the header as `Traceparent`, with a capital letter; HTTP header names don't depend on case.

## Reference

- [W3C Trace Context](https://www.w3.org/TR/trace-context/) (Recommendation, 23 November 2021): `traceparent` (§3.2), `tracestate` (§3.3)
- [W3C Trace Context Level 2](https://www.w3.org/TR/trace-context-2/) (Candidate Recommendation Draft, 28 March 2024): the random flag (§3.2.2.5.2)
- [OpenTelemetry trace API](https://opentelemetry.io/docs/specs/otel/trace/api/): span, span kind, status
- [OpenTelemetry traces](https://opentelemetry.io/docs/concepts/signals/traces/): spans, root spans, span context
- [OTLP specification](https://opentelemetry.io/docs/specs/otlp/): ports, paths, encodings
- [trace.proto](https://github.com/open-telemetry/opentelemetry-proto/blob/main/opentelemetry/proto/trace/v1/trace.proto): OTLP's span message, its kinds and flags
- [SDK environment variables](https://opentelemetry.io/docs/specs/otel/configuration/sdk-environment-variables/): propagators, the batch span processor
- [Collector configuration](https://opentelemetry.io/docs/collector/configuration/): receivers, processors, exporters, extensions, pipelines
- [Jaeger documentation](https://www.jaegertracing.io/docs/latest/): Jaeger v2, its APIs and storage
- [W3C Baggage](https://www.w3.org/TR/baggage/) (Candidate Recommendation Snapshot, 30 May 2024): the `baggage` header and its limits (§3)
- [OpenTelemetry baggage](https://opentelemetry.io/docs/concepts/signals/baggage/): baggage against attributes, and its security caution
- [OpenTelemetry trace SDK](https://opentelemetry.io/docs/specs/otel/trace/sdk/): the batching processor's full queue, the random flag on new trace IDs
