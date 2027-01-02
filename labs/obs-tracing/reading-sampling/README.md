# Keeping some traces: head sampling, tail sampling and exemplars

## Introduction

**Where this picks up.** `trace-primer` told tracing's story, from Google's Dapper to Jaeger, OpenTelemetry and the World Wide Web Consortium (W3C) Trace Context header, and read one request as a trace. It also noted that a trace costs more per request than a metric or a log line. This lesson is about that cost, and the ways of paying less of it.

**The problem.** A busy service handles thousands of requests a second. Tracing all of them means four, ten or a hundred spans per request, each one sent over the network, received, indexed and stored. Most of those traces show a request that went fine, and nobody will ever open them. So almost every tracing deployment keeps only some: it **samples**.

The question is which ones. Keep one in ten at random and you keep one in ten of the rare failures too, which are the traces you wanted. Keep the failures and the slow ones, and you must wait until a request has finished to know which it was. The two answers have names: **head sampling**, deciding at the start, and **tail sampling**, deciding at the end ([Sampling](https://opentelemetry.io/docs/concepts/sampling/)).

A metric, on the other hand, counts every request at almost no cost. So a team usually notices a problem on a metric and explains it with a trace. An **exemplar** is the bridge: a trace ID stored with one of the metric's measurements.

**Where it came from.** Sampling was there from the start of tracing at scale. Google's Dapper paper of 2010 calls sampling necessary for low overhead, especially in highly optimized web services that are sensitive to latency, and reports, as the surprise, that a sample of one in thousands of requests was enough for many common uses ([Sigelman et al., 2010](https://static.googleusercontent.com/media/research.google.com/en//archive/papers/dapper-2010-1.pdf), §1.1). Its reasoning for busy services: "If a notable execution pattern surfaces once in such systems, it will surface thousands of times" (§4.5). How Dapper's own sampling rules changed once it ran is told in a fold in "Head sampling: decide at the start".

**Where this lesson fits.** This is the second lesson of "Tracing with OpenTelemetry", after `trace-primer`. The shop series then does what this lesson describes: `trace-shop-sampling` runs both samplers, and `trace-shop-exemplars` follows an exemplar from a burn-rate alert to its trace.

## Before you start

- `trace-primer`: spans, traces, the `traceparent` header and its sampled flag, and the OpenTelemetry Collector's pipelines.
- `auto-observability-primer`: Prometheus histograms and their buckets.

## The big picture

The arithmetic is simple and it is what drives the choice. In the shop each order makes four spans, two in each service, so 200 orders are 800 spans: the Collector's counter read exactly that, 800 accepted, in a capture of `trace-shop-sampling` with every order recorded. A service whose requests each make tens of spans multiplies that again. Each kept span costs the service's CPU to build and send, the network to carry, and the store's disk and memory to index; sampling cuts all of them, and the only question is where to cut.

**Why a sample is enough.** OpenTelemetry's sampling page gives the reason sampling is preferred over other ways of cutting cost, such as filtering or aggregating: a well-chosen sample is **representative**, a smaller group that stands for the larger one, and that can be checked mathematically. The more data a system makes, the smaller the share it needs; for high-volume systems a rate of 1% or lower is common ([Sampling](https://opentelemetry.io/docs/concepts/sampling/), "Why sampling?").

The same page lists when not to sample: systems that make very little data, tens of small traces a second or fewer, and data that rules forbid dropping ("When not to sample").

```show
title: "Where the keep-or-drop decisions are made"
text: "Step through trace-shop-sampling's two samplers: the head one in front's SDK, the tail one in the Collector."
simplifies: "The two run in different parts of the lab; here they're drawn on one order's way."
scene:
  type: ladder
  from: "trace-shop-sampling configs; capture dispatch 20261224-191540-build-obs-tracing"
  parties: [{front: "front (SDK)"}, {back: "back (SDK)"}, {col: "Collector"}, {jae: "Jaeger"}]
simulate:
  - caption: "An order starts at front. With parentbased_traceidratio 0.1, front's sampler decides now, from the trace ID. In the capture, 6 of 60 orders were kept."
    mark: {front: "head: 10%"}
  - caption: "The decision travels to back in traceparent's sampled flag, and back's parent-based sampler follows it."
    send: [{from: front, to: back, label: "GET /stock, flags 03"}]
  - caption: "Both services send the spans they recorded to the Collector, over OTLP."
    send: [{from: front, to: col, label: "spans"}, {from: back, to: col, label: "spans"}]
  - caption: "In the lab's second half, front records every order and the Collector decides instead: it holds each trace 5 s (decision_wait), then its policies vote."
    mark: {col: "tail: 3 policies"}
  - caption: "Only kept traces reach Jaeger. What either sampler dropped is gone: nothing can bring it back later."
    send: [{from: col, to: jae, label: "kept traces"}]
```

This lesson has nothing to run; its numbers come from `trace-shop-sampling` and `trace-shop-exemplars`.

```mermaid
flowchart LR
  R["request starts"] --> H{"head: keep?<br/>(SDK, from the trace ID)"}
  H -->|"no: sampled=0"| X["not recorded"]
  H -->|"yes: sampled=1"| S["spans sent"]
  S --> C["Collector"]
  C --> T{"tail: keep?<br/>(whole trace: error? slow?)"}
  T -->|no| D["dropped"]
  T -->|yes| J["trace store"]
```

### Concepts for this lesson

- **Sampling.** Recording or keeping only some traces, chosen by a rule.
- **Sampler.** The rule, in the Software Development Kit (SDK), that decides whether a new span is recorded.
- **Head sampling.** Deciding when the trace's first span starts, before anything is known about the request.
- **Tail sampling.** Deciding after the trace's spans have arrived, in a Collector that sees them all.
- **Parent-based.** A sampler that follows the decision of the span's parent, carried in the sampled flag.
- **Policy.** One rule of a tail sampler: keep errors, keep slow traces, keep a share of the rest.
- **Exemplar.** A measurement of a metric stored with the trace context it was made in.

```quiz
question: "A team keeps one trace in ten, chosen at random when each request starts. Its service fails one request in a thousand. What does the trace store hold of the failures?"
choices:
  - text: "All of them, since failures are what tracing is for"
    why: "A random choice at the start can't know which requests will fail, so it treats a failure like any other request."
  - text: "About one in ten of them"
    correct: true
    why: "The decision is made before the request does anything, so failures are kept at the same rate as everything else: about one in ten."
  - text: "None, since failed requests aren't traced"
    why: "A failed request is traced like any other; the sampler just doesn't prefer it."
```

## Head sampling: decide at the start

The SDK's sampler runs when a span is created. OpenTelemetry's SDK specification defines three outcomes: `DROP`, not recorded; `RECORD_ONLY`, recorded for the SDK's processors but not exported; `RECORD_AND_SAMPLE`, recorded, the sampled flag set, and exported ([trace SDK](https://opentelemetry.io/docs/specs/otel/trace/sdk/), "Sampling"). The built-in samplers are chosen with `OTEL_TRACES_SAMPLER` ([SDK environment variables](https://opentelemetry.io/docs/specs/otel/configuration/sdk-environment-variables/)):

| Sampler | Decision |
|---|---|
| `always_on` | every span |
| `always_off` | none |
| `traceidratio` | a share, `OTEL_TRACES_SAMPLER_ARG` from 0 to 1, chosen from the trace ID |
| `parentbased_always_on` | the parent's decision; every root span. The default |
| `parentbased_always_off` | the parent's decision; no root span |
| `parentbased_traceidratio` | the parent's decision; a share of root spans |

Two things make head sampling work across services.

**Decide from the trace ID.** `traceidratio` doesn't roll a die: the specification requires a deterministic hash of the trace ID, so a given trace ID gets the same decision in every service, and a higher ratio keeps every trace a lower one keeps ([trace SDK](https://opentelemetry.io/docs/specs/otel/trace/sdk/), "TraceIdRatioBased"). It also says the exact hash was never specified, so two languages' SDKs may disagree, and recommends it only for root spans.

Its newer replacement, the `ProbabilitySampler`, compares the trace ID's right-most 56 bits with a threshold. That is why W3C Trace Context Level 2 adds the **random** flag: it promises those right-most 7 bytes are random, so a decision made from them really is a fair share ([Trace Context Level 2](https://www.w3.org/TR/trace-context-2/), §3.2.2.5.2).

**Why the trace ID, and not a coin.** A decision made from the trace ID is the same wherever it is made, so it keeps or drops whole traces, never single spans. Dapper sampled this way too (see the fold below). W3C Trace Context wants random trace IDs for the same purpose: randomness lets a tracing tool base its sampling decision on the trace ID and avoid propagating any extra sampling context ([W3C Trace Context](https://www.w3.org/TR/trace-context/), §8.2).

**Why two places to decide.** A sampler in the SDK is a setting in every deployed program, and changing it quickly in all of them is hard. A Collector is one place, where a single setting changes what is kept without touching any service. Dapper's authors kept two sampling settings for this reason ([Sigelman et al., 2010](https://static.googleusercontent.com/media/research.google.com/en//archive/papers/dapper-2010-1.pdf), §4.6).

<details class="deeper"><summary>Going deeper: how Dapper's sampling changed</summary>

**What the first scheme got wrong.** Dapper's first production version sampled every process at Google with one probability, on average one trace in 1,024. That worked for high-traffic services, but low-traffic ones could miss important events at that rate, and fixing it meant overriding the rate by hand, the kind of manual work Dapper had tried to avoid. The authors' answer was adaptive sampling: configure a desired number of sampled traces per unit of time, not a probability, so quiet services sample more and busy ones less. The probability actually used is stored with each trace, so tools can still count correctly (§4.4).

**A second round of sampling.** Dapper also sampled in its collection system, from the trace ID: it hashed each span's trace ID to a number between 0 and 1 and kept the span only when that number was below a configured coefficient. In the authors' words, depending on the trace ID meant they "either sample or discard entire traces rather than individual spans" ([Sigelman et al., 2010](https://static.googleusercontent.com/media/research.google.com/en//archive/papers/dapper-2010-1.pdf), §4.6).

Dapper's authors explain why they kept two sampling settings instead of one. They would have preferred a single parameter, but the runtime rate is set in every deployed program, and adjusting it quickly in all of them wasn't feasible. So they set the programs to sample slightly more than the repository could take, and throttled what was written with the collector's coefficient, a single setting in one configuration file (§4.6). The Collector plays the same part here: a setting in one place that changes what is kept, without touching any service.

</details>

**Follow the parent.** Most services don't decide at all. The first service decides at the root span; every other one runs a parent-based sampler and follows the **sampled flag** that arrives in `traceparent`. One decision, at the head, then carried to every service the request reaches. The specification is careful to call the flag a recommendation (§3.2.2.5.1 of [Trace Context](https://www.w3.org/TR/trace-context/)): a service may record more, but then its spans have no parent in the store.

**The cost of following.** A flag a service obeys is also a flag a stranger can set. The Recommendation's security section warns that a service with a public API that "naively continues any trace with the sampled flag set" lets an attacker overwhelm it with tracing overhead, forge trace ID collisions that make the monitoring data useless, or run up the bill of a hosted tracing vendor.

Its suggested defenses are different tracing behavior for authenticated and unauthenticated requests, and rate limits on what is recorded ([W3C Trace Context](https://www.w3.org/TR/trace-context/), §7.2). Starting a new trace at the edge, which the privacy section allows a service to do (§6.1), is another way not to follow a stranger's flag.

```show
title: "One decision, carried to every service"
text: "Step through a head-sampled order: front decides, back follows the flag."
simplifies: "Two services; the decision is shown for one kept and one dropped order."
scene:
  type: ladder
  from: "trace-shop capture, Dec 25 (dispatch 20261224-191540-build-obs-tracing)"
  parties: [{front: "front (decides)"}, {back: "back (follows)"}]
simulate:
  - caption: "An order arrives. front's root span asks the sampler: the trace ID falls outside the 10%. Not sampled; flags 02."
    mark: {front: {text: "sampled=0", tone: muted}}
  - caption: "The context still propagates, with the sampled bit clear. back's parent-based sampler follows it: back records nothing either."
    send: [{from: front, to: back, label: "traceparent ...-02"}]
    mark: {back: {text: "not recorded", tone: muted}}
  - caption: "The next order's trace ID falls inside the 10%. front records and samples it: flags 03. In the capture, 8 of 58 headers on r1's link to r2 had 03, 50 had 02."
    mark: {front: {text: "sampled=1", tone: ok}}
  - caption: "back sees the sampled bit and records its spans too. The trace is whole in the store: four spans, both services."
    send: [{from: front, to: back, label: "traceparent ...-03"}]
    mark: {back: {text: "recorded", tone: ok}}
```

In a capture of `trace-shop-sampling` with front at `parentbased_traceidratio` 0.1, a 30-second tcpdump on r1's link to r2 counted the flags of front's requests to back, then printed one header of each kind:

```text
traceparent headers: 58
     50 flags 02
      8 flags 03
Traceparent: 00-6e5658068d82d1f928db6da31945c1d8-fcd1f972bc38eff6-02
Traceparent: 00-29275307f820c4780f828cadf8150616-ac99864782cfaafe-03
```

Every header carries the random flag (02); only the sampled ones add 01, for 03.

**What it costs and saves.** Head sampling is cheap: a span that isn't sampled is never sent, so the services, the network and the Collector all carry only the kept share. In a capture of `trace-shop-sampling`, a 10% sampler on 200 orders kept 15, and 60 spans reached the Collector instead of 800.

**What it misses.** The decision is made before the request does anything. It can't prefer failures or slow requests, because they haven't failed or been slow yet. In the same run, back failed 10 of the 200 lookups, and the head sampler kept 2 of those 10.

**What "parent-based" means exactly.** A parent-based sampler isn't one rule but five, picked by where the span's parent is ([trace SDK](https://opentelemetry.io/docs/specs/otel/trace/sdk/), "ParentBased"):

| The new span's parent | Delegate | Default |
|---|---|---|
| none: it's a root span | `root` | must be given; `traceidratio` in the shop |
| in another process, sampled | `remoteParentSampled` | always on |
| in another process, not sampled | `remoteParentNotSampled` | always off |
| in this process, sampled | `localParentSampled` | always on |
| in this process, not sampled | `localParentNotSampled` | always off |

back's server span has a remote parent, front's client span, so the second or third row decides, from the flag in `traceparent`. front's client span has a local parent, front's own root span, so the fourth or fifth row decides, from the root span's decision. Only front's `GET /order` span ever reaches the ratio. The Python SDK's `ParentBased` has the same five, with the same defaults ([sampling.py](https://github.com/open-telemetry/opentelemetry-python/blob/main/opentelemetry-sdk/src/opentelemetry/sdk/trace/sampling.py)).

**Recording without sampling.** The middle outcome, `RECORD_ONLY`, is for spans a service wants to see itself but not send: its span processors get the span, but the sampled flag stays clear and the exporter never sees it ([trace SDK](https://opentelemetry.io/docs/specs/otel/trace/sdk/), "Sampling"). None of the built-in samplers above returns it; it's there for a custom sampler, for instance one that feeds local statistics from every request while exporting only a share.

<details class="deeper"><summary>Going deeper: the 10% sampler's arithmetic, on two captured trace IDs</summary>

The specification leaves `traceidratio`'s exact hash open, so look at what the Python SDK actually does ([sampling.py](https://github.com/open-telemetry/opentelemetry-python/blob/main/opentelemetry-sdk/src/opentelemetry/sdk/trace/sampling.py), `TraceIdRatioBased`). It isn't a hash at all. It takes the trace ID's low 64 bits, the right-most 16 hexadecimal digits, as a number, and samples when that number is below a **bound**:

$$\text{bound} = \text{round}(\text{rate} \times 2^{64})$$

For a rate of 0.1 the bound is a tenth of 2⁶⁴, `0x1999999999999a00` in hexadecimal (the last digits come from 0.1's rounding as a floating-point number). A trace ID whose low 64 bits are random lands below it one time in ten.

The two headers the capture printed bear it out:

| traceparent | low 64 bits of the trace ID | as a share of 2⁶⁴ | below 0.1? | flags |
|---|---|---|---|---|
| `00-6e56...c1d8-fcd1...eff6-02` | `28db6da31945c1d8` | 0.160 | no | `02`, not sampled |
| `00-2927...0616-ac99...aafe-03` | `0f828cadf8150616` | 0.061 | yes | `03`, sampled |

So, for this SDK at 0.1, you can read the decision off the header: a trace is kept when the low half of its trace ID, read as one number, is below `1999999999999a00`. A low half starting with `0` is always kept, one starting with `2` to `f` never, and one starting with `1` depends on the digits after it. Any service that runs the same code on the same trace ID gets the same answer, which is what the specification asks: a deterministic decision from the trace ID, and a higher ratio keeps every trace a lower one keeps.

The catch the specification warns about is that other languages' SDKs may compute it differently, from other bits, so a Go service and a Python service at the same ratio can disagree on a trace. That's why it recommends the ratio only at the root, with every other service following the flag.

</details>

<details class="deeper"><summary>Going deeper: the newer ProbabilitySampler and its threshold in tracestate</summary>

OpenTelemetry has deprecated `TraceIdRatioBased` in favor of a `ProbabilitySampler` whose algorithm is specified to the bit, so every language decides alike; the old one stays until at least 1 January 2027 ([trace SDK](https://opentelemetry.io/docs/specs/otel/trace/sdk/), "TraceIdRatioBased", "ProbabilitySampler"). The new one is still marked Development.

It works the other way round from the Python ratio sampler ([TraceState: probability sampling](https://opentelemetry.io/docs/specs/otel/trace/tracestate-probability-sampling/)). It takes a **randomness value** R, the trace ID's right-most 56 bits (the 7 bytes Level 2's random flag vouches for), and a **rejection threshold** T:

$$T = (1 - p) \times 2^{56}$$

and keeps the span when R ≥ T. For p = 0.1, T is 0.9 × 2⁵⁶, `0xe66666...` For 1%, the specification's own example gives `0xfd70a4` followed by zeros. A kept span records its threshold in `tracestate`, as `ot=th:` and the hexadecimal digits with trailing zeros removed: `ot=th:fd70a4` for 1%, so every service downstream, and the trace store, knows what share the trace stands for. If a caller supplies its own randomness instead, it travels as `rv` in the same `ot` entry.

Recording the share with the trace is an old idea. Dapper's adaptive sampler stored the probability it actually used with each trace, so that analysis tools could account accurately for how often each kind of trace really happened ([Sigelman et al., 2010](https://static.googleusercontent.com/media/research.google.com/en//archive/papers/dapper-2010-1.pdf), §4.4). Without it, a trace kept at 1% and one kept at 100% look alike in the store, and a tool can't scale either back up to the number of requests it stands for.

Try the two captured IDs with it: their right-most 56 bits are `db6da31945c1d8` and `828cadf8150616`, both below `e66666...`, so a ProbabilitySampler at 10% would have dropped both, though the Python sampler kept the second. Neither is wrong; they are two different fair rules over different bits. It's exactly why mixing them across services breaks traces, and why the parent-based design has one service decide.

</details>

```quiz
question: "front's sampler runs at a ratio of 0.1, and you raise it to 0.2. What happens to the traces that 0.1 would have kept?"
choices:
  - text: "They are all still kept, along with as many again"
    correct: true
    why: "The decision is a comparison of the trace ID with a bound; doubling the bound keeps everything below the old bound and adds what lies between the two. The specification requires exactly that."
  - text: "About half of them are still kept, since it's a new random draw"
    why: "Nothing is drawn: the same trace ID always gives the same answer at a given ratio, and a higher ratio keeps a superset."
  - text: "back starts keeping traces front dropped"
    why: "back follows front's flag. It keeps exactly what front keeps, at either ratio."
```

```quiz
question: "With head sampling at 10%, back's lookup fails on an order whose root span front didn't sample. Can anything still keep that failed order's trace?"
choices:
  - text: "Yes: back can set the sampled flag on its error span"
    why: "back follows the clear sampled flag and records nothing; even a sampler that recorded on its own would make a span whose parent is missing from the store."
  - text: "Yes: the Collector's tail sampler can keep it later"
    why: "The tail sampler only sees spans that reach it. front and back didn't send any for this order."
  - text: "No: nothing was recorded, so the trace never existed outside the request"
    correct: true
    why: "The decision was made at front's first span, before the lookup failed. Only metrics and logs, which count every order, saw the failure."
```

## Tail sampling: decide at the end

The other way is to record everything at the services and decide later, where the whole trace can be seen: in a Collector. The Collector's `tail_sampling` processor holds the spans of each trace in memory, waits `decision_wait` after the trace's first span arrives (30 seconds by default), then runs its **policies** ([tail sampling processor 0.167.0](https://github.com/open-telemetry/opentelemetry-collector-contrib/blob/v0.167.0/processor/tailsamplingprocessor/README.md)):

| Policy type | Keeps a trace when |
|---|---|
| `status_code` | a span has the status listed, such as `ERROR` |
| `latency` | the trace lasted longer than a threshold |
| `probabilistic` | it falls in a percentage of all traces |
| `string_attribute`, `numeric_attribute` | a span has an attribute with a listed value or range |
| `rate_limiting` | fewer than a number of spans per second have been kept |
| `and`, `not`, `composite` | a combination of other policies |
| `drop` | its sub-policies match: the trace is dropped, whatever the others say |

The README's "Policy Decision Flow" says how they combine: a `drop` decision means the trace is not kept; otherwise, if any policy says sample, it is kept; anything else, and it is dropped. So a common set is "every error, every slow trace, and a small share of the rest", which `trace-shop-sampling` builds.

**Why decide at the end at all.** Head sampling's main limit is one that matters to an on-call engineer: it can't look at the trace, so on its own it can't promise to keep every trace with an error in it. OpenTelemetry's sampling page puts it strongly: for larger systems that must sample, tail sampling is "almost always necessary" to balance the amount of data against how useful it is ([Sampling](https://opentelemetry.io/docs/concepts/sampling/), "Head Sampling", "Tail Sampling").

Dapper's second round of sampling (in the fold under head sampling) sat in the collection pipeline too, but it was still blind to what a trace held: it judged the trace ID alone. A tail sampler differs in exactly that: it judges on what the trace contains.

```show
title: "Three policies vote on 200 orders"
text: "trace-shop-sampling's tail sampler: what each policy voted, and what was kept."
simplifies: "Counts from one captured run of 200 orders with 5% of lookups failing."
scene: {type: table, from: "trace-shop capture, Dec 25 (dispatch 20261224-181641-build-obs-tracing)"}
tables:
  "policy votes":
    columns: [policy, sampled, not]
    rows:
      - ["errors (ERROR)", "13", "187"]
      - ["slow (> 200 ms)", "0", "200"]
      - ["one-in-ten (10%)", "20", "180"]
      - ["kept, any policy", "32", "168"]
simulate:
  - caption: "13 orders failed in this run. The errors policy saw each trace whole, Error spans included, and voted for all 13."
    mark: {"policy votes": {"errors (ERROR)": {sampled: ok}}}
  - caption: "No order took 200 ms: the slow policy kept nothing. With a delayed link it would keep every order."
    mark: {"policy votes": {"slow (> 200 ms)": {sampled: muted}}}
  - caption: "One in ten of all traces: 20. One of them was also an error, so 32 traces were kept, not 13 + 20 = 33."
    mark: {"policy votes": {"one-in-ten (10%)": {sampled: info}, "kept, any policy": {sampled: ok}}}
```

**What it costs.** Everything the head sampler saved: every span leaves every service and reaches the Collector, 800 in that run against 60. The Collector holds every span for `decision_wait`, in memory, room for 50,000 traces by default. OpenTelemetry's own sampling page lists the downsides: tail sampling is hard to implement, hard to operate, and often vendor-specific ([Sampling](https://opentelemetry.io/docs/concepts/sampling/), "Tail sampling").

**Where it breaks.** All spans of one trace must reach the same Collector, or each sees only part and decides on part. With several Collectors, the README recommends two layers of Collectors: a first layer with the load-balancing exporter, which sends all spans of a trace to the same Collector, and a second layer that samples.

**Both at once.** The two combine. A head sampler at 50% halves the load on everything; a tail sampler behind it keeps the errors among what's left. The errors the head sampler dropped are lost for good.

The tail sampler even has a policy for that layout, `trace_flags`, which keeps a trace if any of its spans arrived with the sampled flag set ([tail sampling processor 0.167.0](https://github.com/open-telemetry/opentelemetry-collector-contrib/blob/v0.167.0/processor/tailsamplingprocessor/README.md)): the head's choice stays kept, and the tail adds what else it finds. OpenTelemetry's sampling page describes the same layout for services with very high volume, and gives its purpose: it is often done to protect the telemetry pipeline from being overloaded ([Sampling](https://opentelemetry.io/docs/concepts/sampling/), "Tail Sampling").

**Spans that come late.** `decision_wait` is a guess at how long a trace takes to arrive. A span that comes after its trace was decided is a **late span**, and the README describes what happens to it. While the trace's decision is still among the `num_traces` the processor holds, the late span gets the same decision. Once the trace has left that buffer, the processor has forgotten it: "it's as if this component has never seen the trace before", and the late span starts a new wait and a new decision, on itself alone.

An optional **decision cache**, `sampled_cache_size` and `non_sampled_cache_size`, remembers the trace IDs of past decisions for longer; both are 0, off, by default. So a `decision_wait` shorter than a service's slowest requests splits those traces, and a policy such as "slow" may then judge only the part that arrived first.

**When the buffer is full.** `num_traces` (default 50,000) is how many traces the processor holds at once. When a new trace arrives and there's no room, the oldest one is removed, possibly before it was decided at all, unless `block_on_overflow` is on, which makes the processor wait for room instead. The README's advice when its `sampling_trace_dropped_too_early` metric climbs is to raise `num_traces`, at the cost of memory.

```show
title: "Head against tail"
text: "The two ways side by side, with trace-shop-sampling's numbers for 200 orders."
simplifies: "One captured run each; the failed orders are a random 5% so the counts differ between runs."
scene: {type: table, from: "trace-shop capture, Dec 25 (dispatch 20261224-181641-build-obs-tracing)"}
tables:
  "200 orders":
    columns: [measure, head, tail]
    rows:
      - ["decided by", "front's SDK", "the Collector"]
      - ["decided when", "first span", "5 s after it"]
      - ["spans sent", "60", "800"]
      - ["failures kept", "2 of 10", "13 of 13"]
simulate:
  - caption: "Head: one decision at front's first span, followed by back through the sampled flag."
    mark: {"200 orders": {"decided by": {head: info}, "decided when": {head: info}}}
  - caption: "Tail: the Collector waits for the trace, then decides on what it did."
    mark: {"200 orders": {"decided by": {tail: info}, "decided when": {tail: info}}}
  - caption: "The trade: head sampling saves the services and the network the 90%; tail sampling sends everything, to keep what matters."
    mark: {"200 orders": {"spans sent": {head: ok, tail: warn}, "failures kept": {head: bad, tail: ok}}}
```

<details class="deeper"><summary>Going deeper: how much a tail sampler holds, worked out for the shop</summary>

A tail sampler's memory is roughly *traces arriving per second × how long each is held × what each trace weighs*. The README gives the knobs, not a formula: `decision_wait` (default 30 s), `num_traces` (default 50,000), and `expected_new_traces_per_sec` (default 0), a hint that only helps it size its data structures ([tail sampling processor 0.167.0](https://github.com/open-telemetry/opentelemetry-collector-contrib/blob/v0.167.0/processor/tailsamplingprocessor/README.md)).

For the shop, with the lab's settings:

| Quantity | Value | Where from |
|---|---|---|
| orders per second | about 5 | `orders --background`, the exemplars step |
| `decision_wait` | 5 s | the sampling step's `collector.yaml` |
| traces held at once | about 5 × 5 = 25 | the two above |
| spans per trace | 4 | every captured order |
| spans held | about 100 | 25 × 4 |

That's nothing. Now take the defaults at a real service's rate, say 2,000 new traces a second, with a 30-second wait: 60,000 traces would need holding, more than the default `num_traces` of 50,000. The oldest would be pushed out before they were decided, and the sampler would drop traces it never judged. Raising `num_traces` avoids that, at the cost of memory, which is the README's advice when traces are dropped too early; covering the rate times the wait is the arithmetic behind it.

What each trace weighs depends on its spans: their attributes, events and names, everything the services put in them. The Collector holds all of it, for every trace, kept or not. So a tail sampler is in effect a short-lived store of every span in the system, and deserves the same care: size it, watch its own metrics, and treat what passes through it as sensitive.

</details>

<details class="deeper"><summary>Going deeper: getting every span of a trace to one Collector</summary>

The tail sampler's statefulness warning is blunt: "All spans for a given trace must be sent to the same Collector instance." Behind an ordinary round-robin load balancer, front's spans and back's spans of one order can land on two Collectors, and each judges half a trace. The `errors` policy on the Collector that got front's spans might still see an error, since front marks its own spans `Error` when back fails, but the `slow` policy could judge only the part it has.

The fix the README recommends is two layers of Collectors. The first layer runs the **load-balancing exporter**, which picks a second-layer Collector for each span by a routing key, by default the trace ID for traces, with consistent hashing, so every first-layer Collector with the same list of backends sends a given trace to the same place ([load-balancing exporter 0.167.0](https://github.com/open-telemetry/opentelemetry-collector-contrib/blob/v0.167.0/exporter/loadbalancingexporter/README.md)). The second layer runs the tail sampler.

The backend list can be static, or come from DNS or Kubernetes. When it changes, some traces are re-routed: with consistent hashing roughly R/N of R routes move when there are N backends, so more backends mean less disturbance. During such a change, spans of one trace can still go to two places. The exporter's README points at the `groupbytrace` processor for when that matters, which gathers a trace's spans first and hands them on together.

</details>

```quiz
question: "A tail sampler runs with the defaults, `decision_wait` 30 s and `num_traces` 50,000, on a service that starts 3,000 traces a second. What goes wrong?"
choices:
  - text: "Nothing: 50,000 is a large number"
    why: "3,000 a second held 30 seconds is 90,000 traces in the buffer at once, nearly twice the room."
  - text: "The oldest traces are pushed out before they are decided, so some are dropped unjudged"
    correct: true
    why: "When a new trace finds no room, the oldest one is removed. With the buffer this short of room, traces leave it before their 30 seconds are up, whatever the policies would have said."
  - text: "New spans are refused at the receiver"
    why: "By default the processor makes room by evicting old traces; only `block_on_overflow` makes it wait for room instead."
```

```quiz
question: "In the tail run of 200 orders, the Collector accepted 800 spans and sent 128 to Jaeger. What does that ratio say?"
choices:
  - text: "The exporter lost 672 spans"
    why: "The exporter sent all it was given. The tail sampler, before it, dropped the traces no policy voted for."
  - text: "32 of the 200 traces were kept, 4 spans each"
    correct: true
    why: "128 / 4 = 32, the global counter's sampled count: 13 errors plus 20 from one-in-ten, with one trace in both."
  - text: "Head sampling was still on at front"
    why: "With head sampling at 10%, only about 80 spans would have reached the Collector, not 800."
```

```quiz
question: "A team runs a 50% head sampler at its services and a tail sampler with an `errors` policy in the Collector. What share of failed requests can it keep?"
choices:
  - text: "All of them: the tail sampler sees every error"
    why: "It sees only the spans the services sent. Half the requests were never recorded, errors included."
  - text: "About half: the ones the head sampler recorded"
    correct: true
    why: "The head halves the load on everything behind it; the tail then keeps every error among what arrives. Errors in the dropped half are gone."
  - text: "None: a head sampler turns tail sampling off"
    why: "The two work in sequence; the Collector's policies still vote on every trace that reaches it."
```

## Exemplars: from a metric to a trace

Metrics count every request; traces explain a few. The usual way to a problem goes through both: an alert fires on a metric, and you want *one* of the requests it counted, with its trace. An **exemplar** is that link: a recorded measurement with the trace ID and span ID it was made in ([metrics data model](https://opentelemetry.io/docs/specs/otel/metrics/data-model/), "Exemplars").

Prometheus reads them in the OpenMetrics text format, after a `#` on a sample's line ([OpenMetrics](https://github.com/prometheus/OpenMetrics/blob/main/specification/OpenMetrics.md), "Exemplars"): a label set, at most 128 characters, the measured value, and optionally a timestamp. Exemplars are allowed on counters and histogram buckets; a bucket line carries at most one. Here is front's from a capture of `trace-shop-exemplars`:

```text
shop_order_duration_seconds_bucket{code="200",le="0.5"} 1731.0 # {trace_id="04fa686660c2e7e008a70d61cbadcefb"} 0.3077578189986525 1798170165.5241096
```

1731 orders took at most 0.5 seconds; the latest one counted in the 250–500 ms bucket took 0.31 seconds, and its trace is `04fa6866...`. Prometheus 2.52 stores exemplars only with `--enable-feature=exemplar-storage`, in a fixed-size circular buffer in memory, sized in the configuration file's `storage: exemplars:` block, and returns them through `/api/v1/query_exemplars` ([feature flags](https://prometheus.io/docs/prometheus/latest/feature_flags/)).

```show
title: "An alert, an exemplar, a trace, the logs"
text: "Step through the path trace-shop-exemplars follows, and what carries the way from each record to the next."
simplifies: "One slow order; the IDs are cut short."
scene:
  type: ladder
  from: "trace-shop capture, Dec 25: trace 1f166053... (dispatch 20261224-181641-build-obs-tracing)"
  parties: [{prom: "Prometheus"}, {jae: "Jaeger"}, {logs: "logs"}]
simulate:
  - caption: "The alert fires on the histogram: too many orders over 250 ms. Metrics count every order, but name none."
    mark: {prom: {text: "alert firing", tone: bad}}
  - caption: "The histogram's exemplar on its 500 ms bucket names one slow order: trace_id 1f166053..."
    send: [{from: prom, to: jae, label: "trace_id 1f166053..."}]
  - caption: "Jaeger has its trace: front waited 307 ms for back, back worked 4.5 ms."
    mark: {jae: {text: "307 ms, back 4.5 ms", tone: warn}}
  - caption: "The same ID is in both services' log lines: what the code wrote while handling it."
    send: [{from: jae, to: logs, label: "grep 1f166053..."}]
    mark: {logs: {text: "2 lines", tone: info}}
```

**Sampling and exemplars together.** An exemplar points at a trace the service *measured*, not one the store *kept*. With head sampling, front adds an exemplar only for orders it sampled, so each one's trace exists. With tail sampling, front samples every order, and an exemplar of a fast order may point at a trace the Collector then dropped. Exemplars of slow or failed requests, the ones you'd follow from an alert, are the ones a latency or error policy keeps.

**Logs too.** The same link works for logs: a log line written inside a span can carry the trace ID and span ID, which OpenTelemetry's log data model has fields for, `TraceId` and `SpanId` ([logs data model](https://opentelemetry.io/docs/specs/otel/logs/data-model/)). In the shop each log line ends with `trace_id=... span_id=...`, so `grep` finds both services' lines for one order.

**What Prometheus keeps of them.** A bucket line shows one exemplar at a time, the latest, so Prometheus gets at most one per bucket per scrape, never one per request. front's scrape runs every 5 seconds in the lab, and in the capture a query over 120 seconds returned 24 exemplars for the 500 ms bucket of the code 200 series: one per scrape.

The rarer 502 orders' series had 14. Prometheus keeps them in its fixed-size buffer until newer ones push them out, and its documentation puts an exemplar holding only a `trace_id` at roughly 100 bytes of memory ([feature flags](https://prometheus.io/docs/prometheus/latest/feature_flags/)). That's why exemplars are cheap enough to be on everywhere: their number grows with the number of series and scrapes, not with traffic.

```quiz
question: "front runs a 10% head sampler. Its 500 ms bucket shows an exemplar with a trace ID. Will Jaeger have that trace?"
choices:
  - text: "Only one time in ten, since 90% of traces aren't kept"
    why: "front adds an exemplar only when the order's span was sampled, so the exemplars come only from the kept tenth."
  - text: "Yes, as long as nothing after front dropped it"
    correct: true
    why: "front.py attaches the exemplar only if the span's sampled flag is set, and a sampled trace is sent. Only a tail sampler behind it, or a store that expired it, could lose it."
  - text: "No: exemplars point at metrics, not traces"
    why: "An exemplar is a measurement with the trace context it was made in; its `trace_id` label is the way to the trace."
```

```quiz
question: "In 120 seconds front answered hundreds of orders, but Prometheus returned 24 exemplars for one bucket. Why so few?"
choices:
  - text: "Exemplar storage is full"
    why: "A full buffer would push old exemplars out, but these are the newest. The number comes from how they are collected."
  - text: "Each scrape shows only the bucket's latest exemplar, and Prometheus scrapes every 5 seconds"
    correct: true
    why: "A bucket line carries at most one exemplar. 120 seconds of 5-second scrapes is 24 looks, so 24 exemplars, whatever the traffic."
  - text: "Only sampled orders get one, and 24 were sampled"
    why: "In that step every order is sampled. The limit is one exemplar per bucket line per scrape."
```

## Burn rate, briefly

The alert in `trace-shop-exemplars` is on a **service level objective** (SLO): 99% of orders within 250 ms. The 1% that may be slower is the **error budget**. The Site Reliability Engineering (SRE) workbook's method alerts on the **burn rate**: how fast that budget is being used, relative to the objective's window ([Alerting on SLOs](https://sre.google/workbook/alerting-on-slos/)).

A burn rate of 1 uses the budget up exactly at the end of the window; a burn rate of 2 uses it up halfway, in 15 days of a 30-day window. In the shop it's simply the share of slow orders divided by 0.01: if 5% of orders are slow, the budget burns 5 times too fast.

A burn rate alone is too jumpy to page on, so the workbook's recommended alerts each pair a **long window** with a **short window** and fire only while both are over the threshold. The long window makes sure enough budget is really gone to be worth waking someone; the short window, 1/12 as long by the workbook's guideline, makes the alert stop soon after the problem does, instead of staying on while the long window slowly forgets.

The budget spent before an alert fires is the burn rate times the long window, divided by the objective's period: 14.4 × 1 hour / 720 hours is 2%.

The lab keeps the first row's burn rate, 14.4, and divides its windows by ten, to 6 minutes and 30 seconds, so a page comes within minutes instead of an hour. In the capture, the 30-second share was already 1, every order slow, at the first reading after a 150 ms delay went on; the 6-minute window took until 104 seconds after the delay to pass 14.4%, and only then did the alert fire. From there the exemplars lead to a slow order's trace, as above.

```show
title: "The workbook's three alerts, and the lab's"
text: "The SRE workbook's recommended burn-rate alerts for a 30-day objective, and the rule trace-shop-exemplars writes."
simplifies: "The workbook's table is for a 99.9% objective; the arithmetic is the same at the lab's 99%."
scene: {type: table, from: "SRE workbook, Alerting on SLOs; trace-shop-exemplars solution/task2/obs.sh"}
tables:
  "burn-rate alerts":
    columns: [alert, long, short, burn rate, budget used]
    rows:
      - ["page, fast burn", "1 hour", "5 min", "14.4", "2%"]
      - ["page, slower", "6 hours", "30 min", "6", "5%"]
      - ["ticket", "3 days", "6 hours", "1", "10%"]
      - ["the lab's page", "6 min", "30 s", "14.4", "(scaled)"]
simulate:
  - caption: "The fast-burn page: 14.4 times too fast for an hour spends 14.4 / 720 of the month's budget, 2%, and the last 5 minutes must agree."
    mark: {"burn-rate alerts": {"page, fast burn": info}}
  - caption: "A slower burn needs longer to matter: 6 times too fast for 6 hours, 5% of the budget, still worth a page."
    mark: {"burn-rate alerts": {"page, slower": info}}
  - caption: "Burning at exactly the budget's rate for 3 days is a ticket, not a page: someone looks during working hours."
    mark: {"burn-rate alerts": {"ticket": muted}}
  - caption: "The lab's rule keeps 14.4 and divides both windows by ten. In the capture it fired 104 s after every order turned slow."
    mark: {"burn-rate alerts": {"the lab's page": ok}}
```

The workbook's own caveat is traffic. The method works when a window holds enough requests for its share to mean something; for a service with 10 requests an hour, one failure is an hourly error rate of 10%. Its suggestions are to generate artificial traffic, to group small services that share a fate into one objective, to make single failures matter less in the client, with retries, or to lengthen the window or lower the objective. The shop sends a steady trickle of orders for exactly that reason.

```quiz
question: "In the capture, every order was slow from the first reading after the delay, yet the alert fired only 104 seconds later. Why?"
choices:
  - text: "Prometheus evaluates its rules only every few minutes"
    why: "The lab's Prometheus evaluates its rules every 5 seconds (`evaluation_interval: 5s`). The wait was in the data, not the schedule."
  - text: "The 6-minute window still held minutes of fast orders, and its slow share needed time to pass 14.4%"
    correct: true
    why: "The alert needs both windows over 14.4. The 30-second window agreed at once, but the long window passes the threshold only once enough slow orders have entered it."
  - text: "The alert waited for the exemplars to arrive"
    why: "The rule reads only the histogram's counts; exemplars play no part in when it fires."
```

## Summary

- Sampling keeps some traces, because every kept span costs the service, the network and the store. A well-chosen sample still stands for the whole.
- Head sampling decides when the root span starts. It is cheap, since a dropped trace's spans are never sent, but it keeps failures only at the same rate as everything else.
- A ratio sampler decides from the trace ID, so the same trace gets the same answer every time and a higher ratio keeps everything a lower one keeps.
- One service decides and the others follow: a parent-based sampler obeys the sampled flag that arrives with the request, so a kept trace is whole.
- Tail sampling decides in the Collector after the trace's spans have arrived, so it can keep every error and every slow trace that reaches it. The price is that every span is sent and held in memory first.
- All spans of one trace must reach the same Collector, or each Collector judges only the part it has.
- Together, the head sampler sets the limit: a tail sampler can't bring back a trace the services never recorded.
- An exemplar carries a trace ID on one of a metric's measurements, which leads from an alert to the trace of one slow request. That trace exists only if no sampler dropped it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Head sampling | Deciding when the trace's first span starts, before anything is known about the request | Head sampling: decide at the start |
| Ratio sampler | A sampler that keeps a set share of traces, chosen from the trace ID | Head sampling: decide at the start |
| Parent-based sampler | A sampler that follows the decision of the span's parent and uses its own rule only for root spans | Head sampling: decide at the start |
| Tail sampling | Deciding after the trace's spans have arrived, in a Collector | Tail sampling: decide at the end |
| Policy | One rule of a tail sampler, such as keep errors or keep slow traces | Tail sampling: decide at the end |
| Decision wait | How long the tail sampler holds a trace after its first span arrives, before it decides | Tail sampling: decide at the end |
| Late span | A span that arrives after its trace was decided | Tail sampling: decide at the end |
| Exemplar | A recorded measurement with the trace ID and span ID it was made in | Exemplars: from a metric to a trace |
| Service level objective (SLO) | The target for a service; the shop's is 99% of orders within 250 ms | Burn rate, briefly |
| Error budget | The share the objective allows to miss the target: 1% here | Burn rate, briefly |
| Burn rate | How fast the error budget is being used, relative to the objective's window | Burn rate, briefly |
| Long and short window | The pair an alert needs over its threshold: the long one shows the burn is serious, the short one ends the alert soon after the problem does | Burn rate, briefly |

## Check your understanding

1. A team samples 1% at the head and wants every failed request too. Why can't the head sampler do it, and what are two ways to get them?
2. front samples 10% with `parentbased_traceidratio` and back uses `traceidratio` 0.1 on its own instead of following the parent. Would most kept traces be whole? Why?
3. A tail sampler with `decision_wait: 5s` receives a trace whose last span arrives 8 seconds after its first. What happens to that span?
4. Three Collectors sit behind a round-robin load balancer, each with the same tail sampling policies. Why do they keep broken traces, and what fixes it?
5. An exemplar on the 25 ms bucket points at a trace Jaeger doesn't have; one on the 500 ms bucket points at one it does. With `trace-shop-sampling`'s tail policies, why?

## Where you'll see this

- `trace-shop-sampling`: a 10% head sampler, then the Collector's tail sampler with error, latency and probabilistic policies, counted.
- `trace-shop-exemplars`: Prometheus with exemplar storage, a burn-rate alert, and the path from the alert to one order's trace and logs.
- `trace-troubleshooting`: a Collector whose pipeline keeps nothing.

## Implementation notes

- The tail sampler counts its decisions in the Collector's own metrics, on port 8888 here: `otelcol_processor_tail_sampling_count_traces_sampled` per policy, and `..._global_count_traces_sampled` for the final decision. They're marked "Development" in the 0.167.0 build, so their names may change.
- `pyite/otel` uses the `otelcol-k8s` build of the Collector, which includes the `tail_sampling` and `probabilistic_sampler` processors; the larger `otelcol-contrib` build has them too (`docs/THIRD_PARTY.md`).
- front.py adds the exemplar itself, with the Prometheus Python client 0.27.0, which writes it only in the OpenMetrics format, the one Prometheus asks for when exemplar storage is on.

## Reference

- [Sampling](https://opentelemetry.io/docs/concepts/sampling/): head and tail sampling, their trade-offs; "Why sampling?" and "When not to sample"
- Benjamin H. Sigelman et al., [Dapper, a Large-Scale Distributed Systems Tracing Infrastructure](https://static.googleusercontent.com/media/research.google.com/en//archive/papers/dapper-2010-1.pdf), Google Technical Report dapper-2010-1, April 2010: sampling for low overhead (§1.1), uniform and adaptive sampling (§4.4), aggressive sampling (§4.5), the second round of sampling in collection (§4.6)
- [OpenTelemetry trace SDK](https://opentelemetry.io/docs/specs/otel/trace/sdk/): samplers and their decisions
- [SDK environment variables](https://opentelemetry.io/docs/specs/otel/configuration/sdk-environment-variables/): `OTEL_TRACES_SAMPLER`, `OTEL_TRACES_SAMPLER_ARG`
- [W3C Trace Context](https://www.w3.org/TR/trace-context/) §3.2.2.5.1 (sampled flag), §6.1 (restarting a trace), §7.2 (denial of service), §8.2 (random trace IDs and sampling); [Level 2](https://www.w3.org/TR/trace-context-2/) §3.2.2.5.2 (random flag)
- [Tail sampling processor 0.167.0](https://github.com/open-telemetry/opentelemetry-collector-contrib/blob/v0.167.0/processor/tailsamplingprocessor/README.md): policies, decision flow, statefulness
- [OpenTelemetry metrics data model](https://opentelemetry.io/docs/specs/otel/metrics/data-model/): exemplars
- [OpenMetrics](https://github.com/prometheus/OpenMetrics/blob/main/specification/OpenMetrics.md): the exemplar format
- [Prometheus feature flags](https://prometheus.io/docs/prometheus/latest/feature_flags/): exemplar storage
- [Alerting on SLOs](https://sre.google/workbook/alerting-on-slos/): burn rate, multiwindow alerts
- [Python SDK sampling.py](https://github.com/open-telemetry/opentelemetry-python/blob/main/opentelemetry-sdk/src/opentelemetry/sdk/trace/sampling.py): `TraceIdRatioBased`'s bound on the low 64 bits, `ParentBased`'s delegates
- [TraceState: probability sampling](https://opentelemetry.io/docs/specs/otel/trace/tracestate-probability-sampling/): the rejection threshold, `ot=th:` and `rv`
- [Load-balancing exporter 0.167.0](https://github.com/open-telemetry/opentelemetry-collector-contrib/blob/v0.167.0/exporter/loadbalancingexporter/README.md): routing by trace ID, consistent hashing, resolvers
