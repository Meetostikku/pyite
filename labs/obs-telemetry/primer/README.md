# Telemetry at scale: from one subscription to a pipeline

## Introduction

**What streaming telemetry is.** Telemetry is what a network reports about itself: counters, states and events, read often enough to draw a graph or ring a pager. The older way to read it is to poll: a manager asks each device, with the Simple Network Management Protocol (SNMP), for each value it wants, again and again. **Streaming telemetry** turns that around. The collector asks once, and the router keeps one long-lived stream open and pushes values on it, on a schedule or the moment they change. On routers this module uses the gRPC Network Management Interface (gNMI), which runs on gRPC, an open-source Remote Procedure Call (RPC) system; *What gNMI is built on*, below, explains why that matters.

**The problem at scale.** At scale, the questions change. Not "how do I subscribe?" but: who opens the connection, and through which firewall? Which encoding, and what does it cost the router and the wire? Which path names, the vendor's own or a shared model? How many series does one subscription create, and what makes that number explode? What does the collector do between receiving an update and storing it? And for routers that have no gNMI server at all, such as FRRouting (FRR), what do you get instead, and what do you lose?

**Where it came from: what operators said about SNMP.** Operators' complaints about the older tools are on record. In June 2002 the Internet Architecture Board held a workshop where network operators and protocol developers talked about network management, and RFC 3535, written up by J. Schoenwaelder in May 2003, records what they said about SNMP, "created in the late 1980s". Among the points: a full device configuration usually can't be fetched over SNMP, bulk transfers such as routing tables perform poorly, Management Information Base (MIB) modules sometimes lag years behind the features they describe, and traps often need follow-up Get requests before anyone knows what they mean ([RFC 3535 §4](https://www.rfc-editor.org/rfc/rfc3535.html#section-4)).

**OpenConfig, and gNMI's specification.** gNMI's home is OpenConfig, whose specification and models are published in OpenConfig's own repositories. OpenConfig describes itself as a working group started by technical contributors from Google, AT&T, British Telecom and Microsoft, and names its problem as the lack of a common way to configure and manage network elements, which it calls a growing source of complexity. It says it isn't a standards organization, and hopes to complement standards work such as that of the Internet Engineering Task Force (IETF) ([OpenConfig: frequently asked questions](https://openconfig.net/docs/faqs/faq/)).

gNMI's specification lists Paul Borman, Marcus Hines, Carl Lebsack, Chris Morrow, Anees Shaikh, Rob Shakir, Wen Bo Li and Darren Loher as contributors, carries a 2016 Google copyright, and its revision history goes back to version 0.2.1 of November 10, 2016. A version was also posted to the IETF as an individual draft; its last revision is dated March 5, 2018, and it expired without becoming a standard ([IETF Datatracker](https://datatracker.ietf.org/doc/draft-openconfig-rtgwg-gnmi-spec/)).

**gRPC and Protocol Buffers.** gNMI's transport, gRPC, came from inside Google too. Google had run a general-purpose remote procedure call system called Stubby for over a decade, but it was too tightly coupled to Google's own infrastructure to release, so in March 2015 Google decided to build the next version of Stubby, reworked onto public standards such as HTTP/2 (version 2 of the Hypertext Transfer Protocol), and make it open source as gRPC ([Louis Ryan, gRPC Motivation and Design Principles, 2015](https://grpc.io/blog/principles/); [About gRPC](https://grpc.io/about/)). Google open-sourced Protocol Buffers, the message format under gNMI, in 2008 ([Protocol Buffers: overview](https://protobuf.dev/overview/)).

**Prometheus, the store at the end.** Prometheus came from SoundCloud, in 2012; `auto-observability-primer` tells its story.

**Where it's used today.** The OpenConfig working group's participants page lists technical contributors from thirty companies, most of them network operators, among them Google, Microsoft, Amazon Web Services, Netflix, Cloudflare, Deutsche Telekom and Verizon ([OpenConfig: participants](https://openconfig.net/about/participants/)). SR Linux, the network operating system this module streams from, ships a gNMI server ([SR Linux 25.7: gNMI](https://documentation.nokia.com/srlinux/25-7/books/system-mgmt/gnmi.html)). On the storage side, Prometheus became the second project to graduate at the Cloud Native Computing Foundation (CNCF), after Kubernetes, in August 2018, a level the CNCF gives for thriving adoption among other things ([CNCF: Prometheus graduates](https://www.cncf.io/announcements/2018/08/09/prometheus-graduates/)).

**Where this lesson fits.** This is the first lesson of the Observability area's telemetry module, after the flow-records module (`obs-flows`). It lays out the choices a telemetry pipeline makes at scale. The three-step `tel-lab` series then builds that pipeline (`tel-lab-pipeline`), compares one counter through SNMP, an exporter and gNMI (`tel-lab-compare`), and turns state changes into pages (`tel-lab-events`). `tel-troubleshooting` closes the module with three broken pipelines to fix.

## Before you start

- `auto-reading-gnmi-telemetry`: the gRPC Network Management Interface (gNMI), its Subscribe modes (once, poll, and a stream that samples on a schedule or sends on change), `sync_response`, which marks the end of the first full copy, and router timestamps.
- `auto-telemetry`: gnmic, a gNMI client, subscribing to one router that runs SR Linux, Nokia's network operating system, and a declarative file with a `file` output.
- `auto-telemetry-frr`: FRRouting (FRR) scraped by Prometheus through `node_exporter` and `frr_exporter`, with Border Gateway Protocol (BGP) events over the BGP Monitoring Protocol (BMP). A **scrape** is Prometheus fetching a page of numbers on a timer.
- `auto-observability-stack`: Prometheus, scrape jobs and the `up` series, which says for each target whether the last scrape worked.
- `snmp-primer`: the five signals (metrics, logs, flow records, streaming telemetry and active probes), and pull against push.

## The big picture

In `auto-telemetry` you subscribed to one router and wrote what it pushed to a file. That's where most first steps stop, with the line "in production, you swap `type: file` for `type: prometheus`". This module is about that swap and everything it brings: many routers, a collector that runs for months, a store that fills up, and a bill for every path you subscribe to.

This lesson has nothing to run. The outputs in it are real: some come from the course's earlier labs, and one from a throwaway FRR container on the image the labs use.

```mermaid
flowchart LR
  S1["srl1, srl2<br/>(SR Linux, gNMI server)"] -->|"Subscribe stream<br/>router pushes"| G["collector: gnmic<br/>subscribe, process, output"]
  G -->|"Prometheus output<br/>(scraped)"| P["Prometheus<br/>time series database"]
  R1["r1, r2 (FRR)<br/>node_exporter, frr_exporter"] -->|"scrape: Prometheus pulls"| P
  P --> GR["Grafana"]
  P --> AM["Alertmanager"]
```

The same picture, played with the numbers from one run of `tel-lab-pipeline`. Watch the two directions: the SR Linux routers push into the collector, and Prometheus pulls from everyone.

```show
title: One pipeline, two ways in
text: "tel-lab-pipeline: srl1 and srl2 stream to gnmic, Prometheus scrapes gnmic's page (Task 2, before any processor) and r1's two exporters (Task 5)."
simplifies: "gnmic and Prometheus run on one host, the collector, drawn here as two boxes. Grafana and Alertmanager are left out."
stage:
  nodes:
    srl1: {at: [110, 90], label: srl1}
    srl2: {at: [110, 300], label: srl2}
    gnmic: {at: [330, 195], kind: server, label: gnmic}
    prom: {at: [560, 195], kind: server, label: Prometheus}
    r1: {at: [560, 360], label: r1 (FRR)}
  links: [srl1-gnmic, srl2-gnmic, gnmic-prom, r1-prom]
tables:
  "samples per scrape":
    columns: [job, every, samples]
    rows:
      - ["gnmic", "10 s", "—"]
      - ["r1-node", "15 s", "—"]
      - ["r1-frr", "15 s", "—"]
simulate:
  - caption: "Push: gnmic subscribed to every interface's statistics on both routers, sample every 10 s. Each router sends its counters on its own connection."
    send:
      - {path: [srl1, gnmic], label: "if-stats", color: "#2b8a3e"}
      - {path: [srl2, gnmic], label: "if-stats", color: "#2b8a3e"}
  - caption: "gnmic keeps the latest value of each counter on a web page, 127.0.0.1:9804. Nothing is stored yet."
  - caption: "Pull: Prometheus scrapes that page every 10 s and finds 144 samples, 72 per router: 4 interfaces times 18 counters."
    send:
      - {path: [prom, gnmic], label: "GET /metrics", color: "#1c7ed6"}
      - {path: [gnmic, prom], label: "144 samples", color: "#c2255c", at: 0.5}
    tables: {"samples per scrape": {set: [["gnmic", "10 s", "144"]]}}
  - caption: "r1 runs FRR and has no gNMI server. Prometheus scrapes its node_exporter (230 samples) and frr_exporter (79), every 15 s."
    send:
      - {path: [prom, r1], label: "scrape", color: "#1c7ed6"}
      - {path: [r1, prom], label: "309 samples", color: "#c2255c", at: 0.5}
    tables: {"samples per scrape": {set: [["r1-node", "15 s", "230"], ["r1-frr", "15 s", "79"]]}}
  - caption: "One store, two ways in: streamed counters arrive by push and wait on gnmic's page; FRR's are fetched only when Prometheus asks."
```

```quiz
question: "In this pipeline, srl1's counters end up in Prometheus. Which side opened the connection that carried them into Prometheus's store?"
choices:
  - text: "srl1, because a gNMI router pushes its updates"
    why: "srl1 pushes to gnmic, over the connection gnmic opened. The last hop is a different connection."
  - text: "Prometheus, by scraping gnmic's page"
    correct: true
    why: "gnmic only keeps the latest values on its page. Prometheus opens that connection at each scrape, so the last hop is pull, even for streamed data."
  - text: "gnmic, by pushing each update to Prometheus as it arrives"
    why: "That is the remote write output (`prometheus_write`), which this lab doesn't use. Its `prometheus` output waits to be scraped."
```

### Concepts for this lesson

- **Target.** The device that answers gNMI requests: here, SR Linux. The program that asks is the **client**, here gnmic.
- **Dial-in and dial-out.** Which side opens the connection: the collector to the router (dial-in), or the router to the collector (dial-out).
- **Encoding.** How a value is written inside a gNMI message: text such as `JSON_IETF`, or binary `PROTO`.
- **Model.** A published tree of data names, written in Yet Another Next Generation (YANG), that a path walks through. A **leaf** holds one value, such as an octet counter; a **container** groups leaves, such as all of an interface's statistics.
- **Origin.** The family of models a gNMI path belongs to: `openconfig`, or a vendor's native models.
- **Series.** In Prometheus, one metric name with one exact set of labels: one line on a graph.
- **Cardinality.** How many series there are. It grows with every new label value.
- **Cadence.** How often a value is sent or collected: a sample interval, or a scrape interval.
- **Event and event processor.** An event is gnmic's own form of a gNMI notification: a name, a timestamp, tags, values and a list of deleted paths ([gnmic: event processors](https://gnmic.openconfig.net/user_guide/event_processors/intro/)). An event processor is a step in gnmic that changes, drops or renames events between subscription and output.
- **Exporter.** A small program on or near a device that turns its state into a page Prometheus scrapes.

## What gNMI is built on

gNMI's stated intention is one service for both configuration and telemetry, so a router needs a single implementation and a management system a single way to talk to it (gNMI specification §1). It runs on gRPC, an open-source Remote Procedure Call (RPC) system: one program calls a function that runs in another, over the network.

Two of gRPC's stated principles matter here: streaming, for sequences of messages that belong together in time, and flow control, which protects one side from an overly active peer ([Louis Ryan, gRPC Motivation and Design Principles, 2015](https://grpc.io/blog/principles/)). For telemetry, the effect is a subscription that is one long-lived stream on one connection, where polling with the Simple Network Management Protocol (SNMP) sends a new request for every reading. Who made gNMI and gRPC, and the complaints about older tools that came before them, are in the Introduction.

## Dial-in and dial-out

gNMI is built so that the **client opens the conversation**: to start a subscription, a client must call the Subscribe RPC on the target, and the session must be encrypted with Transport Layer Security (TLS), with both ends authenticated (gNMI specification §3.1, §3.5.1.1). Normally the client also opens the Transmission Control Protocol (TCP) connection. That's **dial-in**: the collector connects into each router. The course's labs reach SR Linux this way on port 57400.

Why log in once, and not on every message? OpenConfig's companion note on gNMI authentication answers it directly: telemetry messages aren't each authenticated with a username and password, "as this is redundant and will not be a performant solution". Instead, every message rides the encrypted stream that was authenticated when it opened, and the Subscribe call itself carries the credentials in its metadata.

Because Subscribe and Get change nothing, the note says they should be allowed for read-only users, so a collector's account never needs the right to change configuration ([gNMI authentication and encryption, v0.1.1](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-authentication.md)). The effect is that credentials are checked when a stream opens, not on each update that flows through it.

Dial-in has a few consequences at scale:

- **The collector must reach every router.** Each router's management address has to be routable from the collector, and every firewall in between must let the collector in.
- **The router's configuration names no collector.** You add a collector, or move one, without touching a single router. The collector holds the list of targets, their addresses and their credentials.
- **The collector does the work of keeping streams alive.** One collector with a thousand streams has to notice when one drops and open it again. gnmic can share that work: in a cluster, its instances agree on a leader through a lock store such as Consul (a service discovery system and distributed key-value store; gnmic takes its locks there), each target is locked to one instance, and when an instance fails, its locks expire and the leader hands its targets to the others ([gnmic: high availability](https://gnmic.openconfig.net/user_guide/HA/)).

**Dial-out** turns the connection around: the router opens it to the collector. gnmic does this with a **tunnel server**, based on the OpenConfig `grpctunnel` project (a TCP-over-gRPC tunnel): targets dial out and register with gnmic's tunnel server, and gnmic then sends its gNMI requests to each target through that tunnel ([gnmic: tunnel server](https://gnmic.openconfig.net/user_guide/tunnel_server/), [grpctunnel](https://github.com/openconfig/grpctunnel)).

Note what doesn't change: gnmic still sends the Subscribe, and the router still answers it. Only the direction of the TCP connection flips. That's what helps a router behind a firewall that allows only outgoing connections, or behind Network Address Translation (NAT): the router can reach out, even though nobody can reach in. The cost is that every router's configuration now names a collector.

Why a general tunnel, and not a dial-out version of Subscribe? OpenConfig's design note for it says several use cases need the direction of the TCP session reversed, and that the options were discussed both for one RPC, such as Subscribe, and more broadly for several services. It settles on one generic tunnel over gRPC, which in its examples carries gNMI, the gRPC Network Operations Interface (gNOI) and Secure Shell (SSH) alike, and lets the router announce each service it offers as a registered target ([gNMI/gNOI/ssh dial-out via grpctunnel](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmignoissh-dialout-grpctunnel.md)). The note doesn't compare the cost of the two approaches.

Other signals in this area already work one way or the other. A Prometheus scrape is dial-in: Prometheus opens the connection to each exporter. BMP can be set up either way, and in `auto-telemetry-frr` FRR's `bgpd` dials out to the collector (Request for Comments (RFC) 7854 §3.2 leaves the direction to configuration). Syslog and flow records are sent by the device to an address in its own configuration.

```show
title: Who opens the connection
text: "The same subscription, set up twice: the collector dials in to srl1, then srl2 dials out to the collector's tunnel server."
simplifies: "TLS, logins and the tunnel's own registration messages are left out."
stage:
  nodes:
    srl1: {at: [130, 110], label: srl1}
    srl2: {at: [130, 290], label: srl2}
    fw: {at: [330, 290], kind: server, label: firewall}
    col: {at: [560, 200], kind: server, label: collector}
  links: [{srl1-col: dial-in}, srl2-fw, {fw-col: dial-out}]
simulate:
  - caption: "Dial-in: the collector opens a connection to srl1's gNMI port and sends Subscribe. srl1's configuration knows nothing about the collector."
    send:
      - {path: [col, srl1], label: "connect, Subscribe", color: "#1c7ed6"}
  - caption: "srl1 pushes updates back on that connection, for as long as it stays open."
    send:
      - {path: [srl1, col], label: "updates", color: "#2b8a3e"}
  - caption: "srl2 sits behind a firewall that lets nothing in. A collector dialing in would be refused."
    send:
      - {path: [col, fw], label: "connect?", color: "#c92a2a"}
  - caption: "Dial-out: srl2 opens the connection itself, outward through the firewall, and registers with the collector's tunnel server."
    send:
      - {path: [srl2, fw, col], label: "connect, register", color: "#e8590c"}
  - caption: "Through that tunnel, the collector sends the same Subscribe, and srl2 answers with updates. The RPC is the same; only who dialed is different."
    send:
      - {path: [col, fw, srl2], label: "Subscribe", color: "#1c7ed6"}
      - {path: [srl2, fw, col], label: "updates", color: "#2b8a3e", at: 0.5}
```

SR Linux 25.7's gNMI page documents its gNMI server and doesn't mention dial-out ([SR Linux: gNMI](https://documentation.nokia.com/srlinux/25-7/books/system-mgmt/gnmi.html)). This module dials in, as every earlier telemetry lab did.

<details class="deeper"><summary>Going deeper: what a gRPC tunnel carries, and who starts the stream</summary>

**The tunnel is a pipe, not a new protocol.** OpenConfig's `grpctunnel` carries TCP sessions inside one gRPC connection. The router (the tunnel client) opens that connection and registers its target. The collector (the tunnel server) then opens sessions back through the tunnel, and over each one it runs ordinary gNMI: the same Subscribe and the same updates as with dial-in ([grpctunnel](https://github.com/openconfig/grpctunnel)).

**Registration starts the stream.** gnmic's tunnel server listens on `tunnel-server.address`. A router that connects registers with an ID and a type; gnmic's documentation shows it logged as `tunnel server discovered target {ID:sr1 Type:GNMI_GNOI}`. For a stream subscription, gnmic sends the Subscribe as soon as a target registers, and stops the stream when the target deregisters. For a one-off request (Get, or a `once` or `poll` subscription), gnmic waits `tunnel-server.target-wait-time` for targets to register, then runs the request through each tunnel ([gnmic: tunnel server](https://gnmic.openconfig.net/user_guide/tunnel_server/)).

**Which subscriptions a newcomer gets.** Rules under `tunnel-server.targets` match a registering target by its `id` (a regular expression such as `.*`) and its `type`, and give it a configuration, with the subscriptions to start. In gnmic's collector mode, those rules live in a config store, `tunnel-target-matches`, and can be changed at run time through its Representational State Transfer (REST) application programming interface (API). The tunnel can have its own TLS settings (`tunnel-server.tls`); with a `ca-file` set, gnmic requires and checks a client certificate from each router.

**Two layers of encryption, on purpose.** gNMI over a tunnel is encrypted twice: once by the tunnel's TLS, and again by gNMI's own. OpenConfig's design note says that's intended. Dropping the tunnel's encryption would also drop authentication at the tunnel, and dropping gNMI's inside an encrypted tunnel would break the end-to-end authentication of the gNMI client, so it recommends strong authentication and encryption at both layers ([gNMI/gNOI/ssh dial-out via grpctunnel](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmignoissh-dialout-grpctunnel.md), "Tunnel establishment"). The tunnel's checks are independent of whatever the session inside it does.

**What it costs.** The router now needs the collector's address, and that address is part of every router's configuration. Moving the collector means changing every router, the opposite of dial-in.

**Who wrote the note.** OpenConfig's design note for the generic dial-out tunnel is by Carl Lebsack ([gNMI/gNOI/ssh dial-out via grpctunnel](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmignoissh-dialout-grpctunnel.md)).

</details>

```quiz
question: "srl2 moves to a branch office behind a firewall that allows only outgoing connections, and you switch it to dial-out through gnmic's tunnel server. What changes?"
choices:
  - text: "srl2 now sends Subscribe to the collector, so the roles of client and target swap"
    why: "The roles stay: gnmic still sends Subscribe and srl2 still answers. Only the direction of the TCP connection flips."
  - text: "srl2 opens the connection, and its configuration now has to name the collector"
    correct: true
    why: "Dial-out turns the connection around, which gets through an outbound-only firewall. The price is that every router's configuration names a collector."
  - text: "Nothing on srl2 changes; gnmic just retries through the firewall"
    why: "A firewall that allows only outgoing connections refuses the collector's connection however often it tries. srl2 has to start it."
```

```quiz
question: "You run three gnmic instances as a cluster with dial-in. One instance crashes. What happens to the routers it was subscribed to?"
choices:
  - text: "Their streams stay down until someone restarts that instance"
    why: "That is what one collector without a cluster does. In a cluster, the failed instance's locks expire."
  - text: "Each router notices and dials one of the surviving instances"
    why: "With dial-in, routers don't know any collector. The collectors decide among themselves."
  - text: "The leader hands those targets to the surviving instances, which subscribe again"
    correct: true
    why: "Each target is locked to one instance in a store such as Consul. When the crashed instance's locks expire, the leader assigns its targets elsewhere."
```

## Encodings, and what they cost

A gNMI message carries a value in one of five encodings (specification §2.3): `JSON`, `BYTES`, `PROTO`, `ASCII` and `JSON_IETF`. Three matter for telemetry:

- **`JSON`.** Every client and target must support it, and it only has to be valid JavaScript Object Notation (JSON): "no additional constraints are placed upon it" (§2.3.1). Two vendors' `JSON` can look different for the same model.
- **`JSON_IETF`.** JSON that follows RFC 7951, the Internet Engineering Task Force's (IETF) rules for writing Yet Another Next Generation (YANG) data as JSON: module-qualified names where a path crosses into another module, lists always as arrays, and 64-bit numbers as quoted strings (RFC 7951 §4, §5.4, §6.1). A target must not mix it with plain `JSON` (§2.3.1). This is the encoding the earlier labs used, and the one you can read.
- **`PROTO`.** Each value as a typed scalar in the message's `TypedValue`: an unsigned integer as `uint_val`, a string as `string_val`, and so on (§2.3.3). It's binary, so you read it only through a tool that decodes it, such as gnmic.

The difference is what travels. With `JSON_IETF`, a subtree goes as one JSON document inside one update: the names of the leaves are text, repeated in every message, and every 64-bit counter is a string the collector has to parse back into a number.

With `PROTO`, each leaf is its own update with a binary value. In Protocol Buffers, the binary message format gNMI's messages are written in, field names never go on the wire (only field numbers), and an integer is a **varint**: 7 bits of the number per byte, so small numbers take few bytes ([Protocol Buffers: encoding](https://protobuf.dev/programming-guides/encoding/)).

But a gNMI path is made of path elements whose names are strings, so with `PROTO` every leaf's update carries its path, unless the request sets a **prefix** that is sent once for the whole notification (specification §2.2.2, [gnmi.proto](https://github.com/openconfig/gnmi/blob/master/proto/gnmi/gnmi.proto)).

As a worked example, take srl1's `ethernet-1/2` in `tel-lab-pipeline`'s dispatch capture, the recorded output of a test run of that lab (Dec 24, 2026, run 20261224-222855), where gnmic's page showed `in-octets` at 13,919 and `in-packets` at 149:

- In `JSON_IETF`, the value alone is `"13919"`, 7 bytes with its quotes, next to its name `"in-octets":`, 12 more, inside a larger document.
- In `PROTO`, 13,919 needs 14 bits, so it's a 2-byte varint, plus 1 byte that says which field it is: 3 bytes. Its path travels separately, as strings, or once in a prefix.

So `PROTO` is smaller for numbers and costs no text parsing at either end, and `JSON_IETF` is easier to read and to debug, and sends a whole container in one update. How much either costs a router's processor depends on the router and its software; this lesson quotes no figure, because none is published for SR Linux that we could check.

Why does JSON_IETF turn a counter into a string at all? Not for gNMI's sake. RFC 7951 says its special handling of 64-bit numbers follows the I-JSON recommendation to write numbers beyond the range of an Institute of Electrical and Electronics Engineers (IEEE) 754 double-precision number as strings ([RFC 7951 §6.1](https://www.rfc-editor.org/rfc/rfc7951.html#section-6.1)). I-JSON, RFC 7493, explains the risk: a receiver can't be expected to treat an integer above 9,007,199,254,740,991 (2⁵³ − 1) as exact, and it names 64-bit integers as the example, because of the limited range of JavaScript numbers ([RFC 7493 §2.2](https://www.rfc-editor.org/rfc/rfc7493.html#section-2.2)).

The string costs bytes and a parse, and in exchange a 64-bit counter arrives exact even at a receiver whose JSON numbers are doubles.

Binary has its own price, which the Protocol Buffers documentation lists: messages aren't compressed, and they don't describe themselves, so you can't fully interpret one without its schema file ([Protocol Buffers: overview](https://protobuf.dev/overview/)). For gNMI that schema is the published gnmi.proto, which defines all its messages in proto3, a version of the Protocol Buffers language (specification §1).

```show
title: The same counters, two encodings
text: "What one sampled update of an interface's counters carries in each encoding."
simplifies: "Two of the 18 statistics counters, with the values srl1 had in tel-lab-pipeline's capture; the gNMI framing around each value is left out."
scene:
  type: table
  from: "values: tel-lab-pipeline capture 20261224-222855; sizes: gNMI spec §2.3, RFC 7951, protobuf"
tables:
  "one sample of ethernet-1/2":
    columns: [what, JSON_IETF, PROTO]
    rows:
      - [values per update, "a whole container", "one leaf"]
      - [leaf names, "text, in every update", "in the path or prefix"]
      - ["in-packets 149", "\"in-packets\": \"149\"", "uint_val, 2-byte varint"]
      - ["in-octets 13919", "\"in-octets\": \"13919\"", "uint_val, 2-byte varint"]
      - [readable by eye, "yes", "no, decode first"]
simulate:
  - caption: "JSON_IETF: the whole statistics container in one update, every name spelled out. In tel-lab-pipeline's capture, srl1's statistics container gave 18 counters per interface."
    mark: {"one sample of ethernet-1/2": {values per update: {JSON_IETF: info}, leaf names: {JSON_IETF: warn}}}
  - caption: "64-bit counters are strings in JSON_IETF (RFC 7951 §6.1): the collector turns \"13919\" back into a number."
    mark: {"one sample of ethernet-1/2": {"in-octets 13919": {JSON_IETF: warn, PROTO: ok}}}
  - caption: "PROTO: a typed binary number per leaf. Both of these take two bytes, plus one for the field."
    mark: {"one sample of ethernet-1/2": {"in-packets 149": {PROTO: ok}, "in-octets 13919": {PROTO: ok}}}
  - caption: "The catch: each PROTO update needs its path, unless the request uses a prefix. And nobody reads PROTO by eye."
    mark: {"one sample of ethernet-1/2": {leaf names: {PROTO: warn}, readable by eye: {PROTO: bad, JSON_IETF: ok}}}
```

Which encodings a target offers, it says in its Capabilities answer. SR Linux 25.7's gNMI page lists `JSON_IETF`, `PROTO` and `ASCII` for structured data ([SR Linux: gNMI](https://documentation.nokia.com/srlinux/25-7/books/system-mgmt/gnmi.html)). A fleet with several vendors usually picks one encoding that all of them support, and sets it once in the collector's file (`encoding:` in gnmic).

<details class="deeper"><summary>Going deeper: counting the bytes of one counter in PROTO and JSON_IETF</summary>

**Where the value sits.** Every gNMI value travels in a `TypedValue` message, and the encoding decides which of its fields is filled ([gnmi.proto](https://github.com/openconfig/gnmi/blob/master/proto/gnmi/gnmi.proto)). With `PROTO`, an unsigned counter goes in `uint_val`, field number 3. With `JSON_IETF`, the whole JSON text goes in `json_ietf_val`, field number 11, as one run of bytes.

**A varint, byte by byte.** Protocol Buffers writes an integer 7 bits per byte, and the top bit of each byte says whether another byte follows ([Protocol Buffers: encoding](https://protobuf.dev/programming-guides/encoding/)). One byte holds 0 to 127, two bytes hold up to 16,383, three up to about 2 million. srl1's `in-packets` of 149 is just past the one-byte limit, so it takes two; `in-octets` at 13,919 still fits in two. In front of the value goes one byte for the field number and wire type (field 3, varint). So 3 bytes for either value, where `JSON_IETF` spends 5 or 7 bytes on the digits and quotes alone, plus the leaf's name.

**Why the counter grows into more bytes.** A 64-bit octet counter on a busy port soon passes 2 million, then billions. A varint grows one byte per 7 bits: a counter near 2⁶⁴ takes 10 bytes. In `JSON_IETF` the same counter is a quoted decimal string, up to 20 digits plus two quotes (RFC 7951 §6.1). So the gap narrows for big numbers, but `PROTO` never needs the text names.

**Where `PROTO` pays.** Each leaf is its own update, and each update has a path. A `Path` is a list of `PathElem` messages, each with a `name` string and a map of keys, so `interface`, `name=ethernet-1/2`, `statistics` and `in-octets` all travel as text, for every leaf, unless the notification has a **prefix** that carries the common part once (gNMI specification §2.4.1). A collector that subscribes with a prefix, or a target that sends one, keeps `PROTO` small; without one, the paths can outweigh the values. That is the purpose the specification gives the prefix: it can be specified "to reduce the lengths of path fields within the message" (§2.4.1).

**What we can't tell you.** No published figure compares the two encodings' processor cost on SR Linux. Measure it on your own targets: same subscription, both encodings, and compare the bytes on the wire and the router's processor load.

</details>

```quiz
question: "Your collector graphs only counters from many vendors' routers, sampled every 10 seconds. Why might you pick `PROTO` over `JSON_IETF`?"
choices:
  - text: "Each counter travels as a small binary number, with no names to repeat and no string to parse"
    correct: true
    why: "A varint takes a few bytes, and the collector reads it as a number. `JSON_IETF` repeats every leaf's name and writes 64-bit counters as strings."
  - text: "`PROTO` is the only encoding every gNMI target must support"
    why: "That is `JSON`, the one encoding the specification requires of every client and target. `PROTO` is optional."
  - text: "`PROTO` sends the whole statistics container in one update"
    why: "It's the other way round: `JSON_IETF` sends a container as one document, `PROTO` one update per leaf."
```

```quiz
question: "You switch a subscription from `JSON_IETF` to `PROTO`, and the bytes on the wire barely drop. What is the most likely reason?"
choices:
  - text: "The counters are too big for varints"
    why: "Even a 64-bit counter takes at most 10 bytes as a varint, no more than its decimal string. Values don't explain it."
  - text: "Each leaf's update carries its full path as strings, and no prefix is set"
    correct: true
    why: "In `PROTO`, every leaf is its own update with its own path. Without a prefix, the path names replace the JSON names you saved."
  - text: "`PROTO` compresses only when TLS is off"
    why: "Nothing in gNMI ties the encoding to TLS. TLS encrypts the bytes; it doesn't change how many the encoding produces."
```

## OpenConfig against native paths

The same counter has two names on SR Linux. Its **native** path follows Nokia's own models, and its **OpenConfig** path follows the vendor-independent models that OpenConfig publishes, led by a working group of network operators ([OpenConfig](https://www.openconfig.net/), [models](https://github.com/openconfig/public)):

| | Native (SR Linux) | OpenConfig |
|---|---|---|
| Octets in | `/interface[name=ethernet-1/2]/statistics/in-octets` | `/interfaces/interface[name=ethernet-1/2]/state/counters/in-octets` |
| Origin | `native` (also `srlinux_native`) | `openconfig` |
| Same on another vendor | no | yes, if that vendor implements the model |

The native path is what `auto-telemetry` used; the OpenConfig path is from the `openconfig-interfaces` model. A gNMI path names its family of models with the **origin** field. The specification says an unset origin should mean `openconfig`, and recommends setting it explicitly (§2.7.1).

SR Linux does it differently: a path with no origin goes to the models set in `system grpc-server yang-models`, and that's `native` unless you change it. SR Linux links its origins, so a change made through one model shows in the other ([SR Linux: gNMI](https://documentation.nokia.com/srlinux/25-7/books/system-mgmt/gnmi.html)). The safe habit at scale is the specification's: write the origin on every path.

How to choose:

- **OpenConfig** gives you one path, one dashboard and one alert rule for every vendor that implements the model, which is the point of it in a mixed fleet.
- **Native** gives you everything the router has, in the shape the router keeps it, including what no shared model covers yet. The cost is one set of paths, processors and dashboards per vendor.

Many fleets use both: OpenConfig for the common things (interfaces, BGP neighbors), native for the rest.

```show
title: One counter, two paths
text: "The same octet counter on srl1, asked for by its native name and by its OpenConfig name."
simplifies: "Paths only; the values and timestamps are left out, and the origin is shown as a word, not as gNMI's field."
scene:
  type: tree
  from: "SR Linux native path from auto-telemetry; OpenConfig path from openconfig-interfaces"
  nodes:
    - {id: srl, label: "srl1"}
    - {id: nat, parent: srl, label: "origin native"}
    - {id: ni, parent: nat, label: "interface"}
    - {id: nk, parent: ni, label: "[name=ethernet-1/2]"}
    - {id: ns, parent: nk, label: "statistics"}
    - {id: no, parent: ns, label: "in-octets"}
    - {id: oc, parent: srl, label: "origin openconfig"}
    - {id: ocs, parent: oc, label: "interfaces"}
    - {id: oi, parent: ocs, label: "interface"}
    - {id: okey, parent: oi, label: "[name=ethernet-1/2]"}
    - {id: ost, parent: okey, label: "state"}
    - {id: oct, parent: ost, label: "counters"}
    - {id: oo, parent: oct, label: "in-octets"}
simulate:
  - caption: "Native: SR Linux's own tree. The interface is a list directly under the root, and its counters are under statistics."
    mark: {nat: info, no: ok}
  - caption: "OpenConfig: an interfaces container holds the list, and the counters sit under state, apart from config."
    mark: {oc: info, oo: ok}
  - caption: "Both end at the same counter. A collector that leaves the origin out gets the native one on SR Linux, and the OpenConfig one on a target that follows the specification's default."
    mark: {no: warn, oo: warn}
```

<details class="deeper"><summary>Going deeper: how a path is written down, and what a wildcard asks for</summary>

**A path is a list of elements.** gNMI doesn't send `/interface[name=ethernet-1/2]/statistics` as one string. It sends a `Path` with an `origin` and a list of `PathElem`s: `interface` with the key map `{name: ethernet-1/2}`, then `statistics`. Each element is a name, and a list element adds its keys as a map of strings ([gNMI path conventions](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-path-conventions.md)). The bracket form you type in gnmic is only how people write it.

**Three kinds of wildcard.** The path conventions define:

- `*` as an element's name: any one level. `/interface/*/in-octets` would match a leaf two levels down.
- `...` as an element's name: any number of levels, "all matching descendents".
- `*` as a key's value: every entry of a list. `/interface[name=*]/statistics` is the path `tel-lab-pipeline` subscribes to.

**The target expands them, and answers without them.** The router turns a wildcard into the paths it has, and the conventions say wildcards "should not appear in paths returned by a device in telemetry notifications". That is why `tel-lab-pipeline`'s capture shows one series per real interface, with `interface_name="ethernet-1/2"` as a label, and not one series for `name=*`. On srl1 the wildcard matched four interfaces, `ethernet-1/1` to `ethernet-1/3` and the management port `mgmt0`.

**Why it matters at scale.** A wildcard is a promise to take whatever the router has, now and later. Add a port, and you get its 18 counters without changing the collector. Add a hundred subinterfaces, and you get those too. A narrower path, or a processor that drops what you don't graph, is what keeps that promise affordable.

</details>

```quiz
question: "Your fleet mixes SR Linux with two other vendors, and you want one dashboard and one alert rule for interface octets on all of them. Which path do you subscribe to?"
choices:
  - text: "The OpenConfig path, with `origin: openconfig` written on it"
    correct: true
    why: "One model, one path, one set of metric names on every vendor that implements it. Writing the origin avoids each router's own default."
  - text: "Each vendor's native path, because native always has more leaves"
    why: "Native may have more, but then you keep one set of paths, processors and dashboards per vendor, which is what you wanted to avoid."
  - text: "The OpenConfig path with no origin, since the specification's default is `openconfig`"
    why: "The specification recommends writing the origin, and SR Linux sends a path with no origin to its native models unless reconfigured."
```

## Cadence against cardinality

Two numbers decide what a telemetry pipeline costs, and they're easy to mix up:

- **Cardinality** is how many series exist: one per metric name and exact set of labels. Prometheus's naming guide warns that "every unique combination of key-value label pairs represents a new time series", and tells you not to put unbounded values in labels, such as user IDs ([Prometheus: naming](https://prometheus.io/docs/practices/naming/)).
- **Cadence** is how often each series gets a new sample: the gNMI sample interval, or the scrape interval.

Samples per second is series divided by interval. Disk is samples per second times how long you keep them times the bytes per sample, and Prometheus stores "an average of only 1-2 bytes per sample" ([Prometheus: storage](https://prometheus.io/docs/prometheus/latest/storage/)).

As a worked example, take 100 routers, 48 interfaces each, and SR Linux's whole `statistics` container, which in `tel-lab-pipeline`'s capture held 18 counters per interface:

- series: 100 × 48 × 18 = **86,400**
- sampled every 10 s: 8,640 samples a second; at 2 bytes each, about **1.5 GB a day**
- sampled every 1 s: 86,400 samples a second, about **15 GB a day**, ten times as much, with the same 86,400 series

A faster cadence multiplies samples, not series. Three things multiply series instead:

- **More leaves.** Subscribing to a whole container when you graph 4 of its 18 counters stores 4.5 times what you use. A processor that drops the other 14, or a narrower path, cuts it.
- **A label that changes.** gnmic's Prometheus output turns the path's keys into labels (`interface_name="ethernet-1/2"`), which is what you want. Its `strings-as-labels` option also turns string values into labels ([gnmic: Prometheus output](https://gnmic.openconfig.net/user_guide/outputs/prometheus_output/)). A string that changes, such as a last-change time or a description someone edits, then starts a new series each time it changes.
- **More targets or keys.** Every new router, interface or BGP neighbor adds its own series. That growth is expected; plan for it.

Why does Prometheus count series this way at all? A dimensional data model was one of the reasons it was built: a multi-dimensional data model is the first feature its builders listed as needed ([Prometheus: Monitoring at SoundCloud](https://developers.soundcloud.com/blog/prometheus-monitoring-at-soundcloud)). Labels, key and value pairs on a metric, are what carry those dimensions ([Prometheus: overview](https://prometheus.io/docs/introduction/overview/)).

The price of that freedom is written into the project's own advice. Each label set is another series, with memory, processor, disk and network costs.

Prometheus's instrumentation guide suggests keeping most metrics below 10 label combinations and looking for another solution above 100, and gives a fleet example: 10,000 nodes make about 100,000 series of one filesystem metric, which Prometheus handles fine, while adding a per-user label for 10,000 users reaches tens of millions ([Prometheus: instrumentation](https://prometheus.io/docs/practices/instrumentation/#do-not-overuse-labels)).

The same rule applies to a path with a wildcard key: each value the key takes, here each interface the router has, makes its own series for every leaf under the path.

```show
title: What one subscription costs
text: "The worked example, changed one lever at a time."
simplifies: "Worked arithmetic from the example above, not a measurement; bytes per sample taken at Prometheus's upper figure of 2."
scene:
  type: table
  from: "worked example; 18 counters: tel-lab-pipeline capture 20261224-222855; bytes: Prometheus docs"
tables:
  "100 routers × 48 interfaces":
    columns: [change, series, "samples/s", "per day"]
    rows:
      - ["18 counters, every 10 s", "86,400", "8,640", "1.5 GB"]
      - ["18 counters, every 1 s", "86,400", "86,400", "15 GB"]
      - ["4 counters, every 10 s", "19,200", "1,920", "0.33 GB"]
      - ["4 counters, string label", "19,200 and rising", "rising", "rising"]
simulate:
  - caption: "The starting point: the whole statistics container every 10 seconds."
    mark: {"100 routers × 48 interfaces": {"18 counters, every 10 s": info}}
  - caption: "Ten times the cadence: ten times the samples and the disk, but the same number of series."
    mark: {"100 routers × 48 interfaces": {"18 counters, every 1 s": {"samples/s": warn, "per day": warn, series: ok}}}
  - caption: "Drop the 14 counters nobody graphs: series, samples and disk all fall by 4.5 times."
    mark: {"100 routers × 48 interfaces": {"4 counters, every 10 s": ok}}
  - caption: "Turn a changing string into a label: each new value is a new series, and the count never stops growing."
    mark: {"100 routers × 48 interfaces": {"4 counters, string label": bad}}
```

The rule that follows is the one `auto-reading-gnmi-telemetry` gave for one router, applied to a fleet: state on change, counters sampled at the slowest cadence that still shows what you need, and only the leaves you'll use. In `tel-lab-pipeline` you count the series in Prometheus and watch the count grow when a processor is taken out.

<details class="deeper"><summary>Going deeper: sample, suppress_redundant and heartbeat_interval</summary>

A `sample` subscription has three knobs in the gNMI specification (§3.5.1.5.2), and gnmic spells them in its subscription file as `sample-interval`, `suppress-redundant` and `heartbeat-interval` ([gnmic: subscriptions](https://gnmic.openconfig.net/user_guide/subscriptions/)).

- **`sample_interval`** is the cadence. Zero doesn't mean "never": the target "MUST create the subscription and send the data with the lowest interval possible for the target". Ask for 0 and you may get far more than you planned.
- **`suppress_redundant`** turns a sample stream into something close to on-change: the target "SHOULD NOT generate a telemetry update message unless the value of the path being reported on has changed". A counter on an idle port, or an error counter that stays at 0, then costs nothing between changes. It's a SHOULD, so a target may still send.
- **`heartbeat_interval`** puts a floor under that silence. With `suppress_redundant`, the target still sends the value once per heartbeat even if it hasn't changed. On an `on_change` subscription, the value "MUST be re-sent once per heartbeat interval regardless of whether the value has changed or not".

**Why a heartbeat matters downstream.** Without one, a quiet path and a dead stream look the same: no updates. A heartbeat gives the collector a value at a known rhythm, so it can tell them apart. It also keeps the value fresh in gnmic's Prometheus output, whose `expiration` drops a metric it hasn't heard about for 60 seconds by default ("Where the stream is stored" below). A heartbeat shorter than the expiration keeps an unchanging on-change value on the page.

**What it does to cost.** Suppression lowers samples on the wire, not series in Prometheus: every leaf you subscribe to is still a series, and Prometheus still stores a sample for it at every scrape while it's on gnmic's page. To cut series, subscribe to fewer leaves or drop them in a processor.

</details>

```quiz
question: "You change every subscription's sample interval from 10 s to 1 s, on the same paths and routers. What happens in Prometheus?"
choices:
  - text: "Ten times as many series, because each sample is a new series"
    why: "A series is a metric name with one exact set of labels. A faster cadence adds samples to the same series."
  - text: "The same series, but up to ten times the samples and disk, if Prometheus scrapes often enough to keep them"
    correct: true
    why: "Cadence multiplies samples, not series. And Prometheus keeps only what it finds at each scrape, so a 10-second scrape would still store one value in ten."
  - text: "Nothing changes, because Prometheus stores only changes"
    why: "Prometheus stores a sample at every scrape, changed or not, at 1–2 bytes each on average."
```

```quiz
question: "Your dashboards use 4 of the 18 counters under `statistics`. Which change cuts both the number of series and the disk they use?"
choices:
  - text: "Sample every 30 s instead of every 10 s"
    why: "Fewer samples, so less disk, but every one of the 18 leaves is still a series."
  - text: "Keep 5 days of samples instead of 15"
    why: "Shorter retention drops old samples sooner. The series, and the samples written each second, stay the same."
  - text: "Subscribe to the 4 leaves only, or drop the other 14 in a processor"
    correct: true
    why: "A leaf that never reaches the output is never a series. In the worked example, that cuts series, samples and disk by 4.5 times."
```

## A collector's three stages

Whatever the tool, a telemetry collector does three things in order: it **subscribes** to targets, it **processes** what comes back, and it **outputs** the result to a store. gnmic, the collector in this module, has a section of its file for each.

- **Subscribe.** `targets:` lists the routers, with their addresses and logins, or loads them from a file, Docker, Consul or a web address (target discovery). `subscriptions:` lists the paths, each with its mode and interval. gnmic turns each update into an **event**: a `name` (the subscription), a `timestamp` (from the gNMI update), `tags` (the path's keys, the subscription and the target), `values` (each leaf's path and value) and `deletes` ([gnmic: event processors](https://gnmic.openconfig.net/user_guide/event_processors/intro/)).
- **Process.** `processors:` defines **event processors**, and each output lists the ones it applies under `event-processors:`, run in the order they're listed. Among them: drop or allow events, delete values whose names match a pattern, convert values to numbers, rewrite strings (shorten a long path into a metric name), add tags, turn values into tags, rate limit, and trigger an action when a value matches.
- **Output.** `outputs:` says where events go. gnmic has outputs for a file, NATS, Kafka, InfluxDB, ClickHouse, Prometheus (scraped, and remote write), OpenTelemetry, a gNMI server, TCP, UDP and SNMP, and the same events can go to several outputs at once ([gnmic: outputs](https://gnmic.openconfig.net/user_guide/outputs/output_intro/)).

```show
title: The pipeline from auto-telemetry, stage by stage
text: "auto-telemetry Task 3's file, read as three stages. This module fills in the middle and swaps the end."
simplifies: "Two subscriptions on one target; the login settings are left out."
scene:
  type: lanes
  from: "auto-telemetry Task 3: telemetry.yaml, gnmic 0.49.0 against SR Linux r1"
  lanes: [{cnt: if-counters}, {st: if-state}]
  slots: [{sub: subscribe}, {proc: process}, {out: output}]
simulate:
  - caption: "Subscribe: two subscriptions to the same router, each with its own mode, over one connection."
    pins: {now: sub}
    mark: {cnt.sub: {text: "sample 3s", tone: info}, st.sub: {text: "target-defined", tone: info}}
  - caption: "Process: nothing in that lab. Every counter under statistics went through, with its full path as the name."
    pins: {now: proc}
    mark: {cnt.proc: {text: "none", tone: muted}, st.proc: {text: "none", tone: muted}}
  - caption: "Output: one file, one JSON event per line. Good for learning; nothing can graph or alert on it."
    pins: {now: out}
    mark: {cnt.out: {text: "file-out", tone: warn}, st.out: {text: "file-out", tone: warn}}
  - caption: "In tel-lab-pipeline the middle gets processors that drop and rename, and the end becomes a Prometheus output that Prometheus scrapes."
    pins: {now: proc}
    mark: {cnt.proc: {text: "processors", tone: ok}, cnt.out: {text: "prometheus", tone: ok}, st.out: {text: "prometheus", tone: ok}}
```

```quiz
question: "An output lists `event-processors: [drop-mgmt, short-names]`. The first drops every event for `mgmt0`; the second shortens metric names. In what order does gnmic apply them?"
choices:
  - text: "In the order the output lists them: drop first, then rename"
    correct: true
    why: "Each output runs its processors in the order its `event-processors:` list names them, on every event."
  - text: "In the order the `processors:` section defines them"
    why: "That section only defines them. The order that counts is the output's own list."
  - text: "All at once, since each processor works on its own copy of the event"
    why: "They are a chain: each one gets the event as the one before left it. A dropped event never reaches the next."
```

```quiz
question: "You want srl1's counters in Prometheus and, in the same pipeline, every raw event kept in Kafka for another team. What do you change in gnmic?"
choices:
  - text: "Run a second gnmic with its own subscriptions to srl1"
    why: "That works, but doubles the work on srl1. One collector can send the same events to several outputs."
  - text: "Add a Kafka output next to the Prometheus output"
    correct: true
    why: "The same events can go to several outputs at once, each with its own processors. The Kafka output can keep every event while the Prometheus one drops and renames."
  - text: "Nothing: Prometheus forwards to Kafka by itself"
    why: "Prometheus forwards only with remote write, to a store that speaks it; it has no Kafka output of its own."
```

## Where the stream is stored

A stream has to land somewhere you can query, graph and alert on. In this area that's Prometheus, and there are two ways to get gnmic's events into it:

- **Scraped.** gnmic's `prometheus` output is a web page, on port 9804 by default, that Prometheus scrapes like any exporter. gnmic builds the page from its in-memory cache when a scrape asks for it ([gnmic: Prometheus output](https://gnmic.openconfig.net/user_guide/outputs/prometheus_output/)).
- **Pushed.** gnmic's `prometheus_write` output sends samples with Prometheus's remote write protocol to a server that accepts it ([gnmic: Prometheus remote write](https://gnmic.openconfig.net/user_guide/outputs/prometheus_write_output/)).

The scraped way has two settings that change what you store, and both surprise people:

- **`export-timestamps`** sends the router's timestamps along with the values. It's off in gnmic's example file.
  - **Off:** Prometheus stamps each sample with its own scrape time. The router's timestamp, the reason `auto-reading-gnmi-telemetry` gave for trusting gNMI rates, is then gone at the last hop.
  - **On:** the router's time reaches Prometheus to the millisecond at best, because the two formats count time differently. gNMI writes a timestamp as a signed 64-bit count of nanoseconds since 1970, signed to match what Go and Java return for that count (specification §2.2.1 and its footnote). A sample line on a Prometheus page carries milliseconds ([Prometheus: exposition formats](https://prometheus.io/docs/instrumenting/exposition_formats/)).
- **`expiration`** is how long a metric lives in gnmic's cache: 60 seconds if you leave it at zero, and a negative value turns it off. An on-change value that doesn't change for longer than that disappears from the page, unless you turn expiration off or the subscription has a heartbeat.

And the scrape interval comes back: however fast srl1 pushes, Prometheus stores what it finds at each scrape. A 1-second sample interval scraped every 15 seconds keeps one value in fifteen.

That is fine for graphs and alerts, and Prometheus says plainly where it isn't: it records numeric time series well, but "if you need 100% accuracy, such as for per-request billing", it isn't a good choice ([Prometheus: overview](https://prometheus.io/docs/introduction/overview/)). For data like that, the page recommends a different system, with Prometheus kept for the rest of the monitoring.

Prometheus keeps its samples on local disk for **15 days** by default, and its own documentation says that store "is not clustered or replicated": treat it as a single-node database. For longer retention or more than one copy, Prometheus sends its samples on with remote write to a long-term store, and reads them back with remote read ([Prometheus: storage](https://prometheus.io/docs/prometheus/latest/storage/)).

That split is deliberate: the same page says local storage is limited to one node's scalability and durability, and that instead of solving clustered storage inside Prometheus, the project offers interfaces to outside storage systems.

Large telemetry pipelines often put a message bus such as Kafka between the collector and the stores, so that several consumers read the same stream, and a store that is down for maintenance catches up afterward.

Here is what that last hop looked like in `tel-lab-pipeline`, where gnmic samples every 10 seconds and Prometheus scrapes it every 10 seconds, with `export-timestamps` not set. `prom` is the lab's small helper that runs a Prometheus query and prints each series' labels and value.

```show
title: From gnmic's page to Prometheus
text: "tel-lab-pipeline after Task 2: gnmic's prometheus output on 127.0.0.1:9804, scraped by the gnmic job."
simplifies: "Two of srl1's 72 lines on the page. The greps that pick srl1 and ethernet-1/2 are cut to …, and so are the source=\"srl1\" and subscription_name=\"if-stats\" labels."
scene: {type: terminal, host: "collector", prompt: "#", from: "tel-lab-pipeline dispatch capture 20261224-222855, gnmic 0.49"}
simulate:
  - caption: "gnmic's page: one line per counter, with the path's key, the target and the subscription as labels. After the value, no timestamp."
    run:
      cmd: "curl -s 127.0.0.1:9804/metrics | grep -v '^#' | … | grep -E 'statistics_in_(packets|octets)\\{'"
      out: |
        gnmic_srl_nokia_interfaces_interface_statistics_in_octets{interface_name="ethernet-1/2",…} 13919
        gnmic_srl_nokia_interfaces_interface_statistics_in_packets{interface_name="ethernet-1/2",…} 149
      hl: {"} 13919": info}
  - caption: "So Prometheus stamps 13919 with its own scrape time. srl1's nanosecond timestamp stopped at gnmic."
    run:
      hl: {"} 13919": warn}
  - caption: "What one scrape stored: 144 samples, 72 per router. The bare 5 counts the series Prometheus writes about the scrape itself, such as up."
    run:
      cmd: "sleep 5; prom 'scrape_samples_scraped{job=\"gnmic\"}'; prom 'count by (source) ({job=\"gnmic\"})'"
      out: |
        __name__=scrape_samples_scraped instance=127.0.0.1:9804 job=gnmic  144
        source=srl1  72
        source=srl2  72
          5
      hl: {"job=gnmic  144": ok}
  - caption: "From here on, each of those 144 series gets one sample per scrape: Prometheus's cadence, not srl1's."
    run:
      hl: {"source=srl1  72": info, "source=srl2  72": info}
```

<details class="deeper"><summary>Going deeper: Prometheus staleness, and what it means for a stream</summary>

**A query looks back.** When you ask Prometheus for a series' value at some moment, it takes the most recent sample before that moment, looking back at most 5 minutes by default (`--query.lookback-delta`) ([Prometheus: querying basics, staleness](https://prometheus.io/docs/prometheus/latest/querying/basics/)). A graph drawn every 15 seconds therefore shows a line even between scrapes.

**A series that disappears is marked stale.** If a scrape no longer returns a series that the last one did, Prometheus writes a staleness marker for it, and queries after that point return nothing for the series, instead of the old value for 5 more minutes. The same happens soon after a whole target is removed.

**What that does to a stream behind gnmic.** gnmic's `prometheus` output drops a metric after its `expiration` (60 seconds by default) if no update refreshed it. For an on-change leaf that simply hasn't changed, the next scrape doesn't find it, Prometheus marks it stale, and the graph shows a gap, although the router and the stream are fine. A heartbeat shorter than the expiration, or `expiration` turned off, keeps it on the page.

**Timestamps change the rule.** The same page says that for exporters that put their own timestamps on samples, which is what `export-timestamps` turns on, series that stop being exported keep their last value for 5 minutes (by default) before disappearing, and are not marked stale at once; the scrape setting `track_timestamps_staleness` changes that. So turning on router timestamps also changes how quickly a vanished series disappears from your graphs.

</details>

```quiz
question: "srl1 samples a counter every 1 second; gnmic's `prometheus` output keeps it, and Prometheus scrapes gnmic every 15 seconds. What ends up in Prometheus for that counter?"
choices:
  - text: "15 samples every 15 seconds, one per update srl1 sent"
    why: "gnmic's page holds only the latest value. A scrape reads the page as it is at that moment."
  - text: "One sample every 15 seconds: the value on the page at each scrape"
    correct: true
    why: "Prometheus stores what it finds when it scrapes. The other 14 updates in each interval replaced each other on gnmic's page."
  - text: "One sample every second, because gnmic pushes each update to Prometheus"
    why: "Only the remote write output pushes. The `prometheus` output waits to be scraped."
```

```quiz
question: "You turn on `export-timestamps` in gnmic's `prometheus` output. What changes in what Prometheus stores?"
choices:
  - text: "Each sample carries srl1's own time, so rates no longer pick up the scrape's jitter"
    correct: true
    why: "The page now has a timestamp after each value, and Prometheus stores that one instead of its scrape time."
  - text: "Prometheus stores every update srl1 sent, not just one per scrape"
    why: "The page still holds only the latest value per series. A timestamp says when that value was taken, not how many there were."
  - text: "A series that leaves the page is marked stale sooner"
    why: "The other way round: Prometheus's docs say series with their own timestamps keep their last value for 5 minutes by default before they disappear."
```

## gNMI next to SNMP and flow records

gNMI doesn't replace the other signals; it answers a different part of the question.

| | SNMP polling | Flow records | gNMI telemetry |
|---|---|---|---|
| Answers | how much, on which interface | who talked to whom, how much | how much, and what changed, on any modeled path |
| Who starts | the manager asks (Get, GetBulk) | the device exports | the collector subscribes, the device pushes |
| Unit of data | one object's value | a record of packets that share a key | one leaf, or a container |
| Named by | an object identifier from a Management Information Base (MIB) | IP Flow Information Export (IPFIX) information elements | a YANG path |
| Short events | only through counters, or traps | inside the record's counts | on-change, as they happen |
| Lesson | `snmp-primer` | `flow-primer` | this module |

SNMP is what most networks already run, and every device speaks it: a manager polls with Get (one request for named values) and GetBulk (one request for many values in a row) (RFC 3416), and the agent sends traps for events. IPFIX records describe traffic, not the device: a record counts the packets that share a set of fields, such as addresses and ports, as the device's metering process saw them (RFC 7011). gNMI streams the device's own state from its YANG tree, on a schedule or as it changes.

In `tel-lab-compare`, the same interface counter comes in three ways, SNMP through snmp_exporter, Prometheus on FRR's node_exporter, and gNMI, and you see which shows a 10-second burst.

Why cadence decides what a poll can see: a rate from a counter is the bytes counted between two readings divided by the time between them. A burst shorter than that gap is spread over the whole gap. Here is the same burst in the FRR twin of that lab, `tel-compare-frr`, which polls r1's interface counter by SNMP and by node_exporter at three intervals.

```show
title: One burst, three cadences
text: "cli1 sends 20 Mbit/s for 10 seconds through r1. Each pipeline then reports the highest rate it recorded (the lab's peaks helper)."
simplifies: "The FRR twin has no gNMI; the gNMI side of this comparison is in tel-lab-compare. Rates as peaks printed them."
scene:
  type: table
  from: "tel-compare-frr dispatch capture 20261224-222926: iperf3 and peaks, Dec 24"
tables:
  "a 20 Mbit/s burst, 10 s long":
    columns: [pipeline, "reads every", "highest rate"]
    rows:
      - ["iperf3 (receiver)", "—", "20.0 Mbit/s"]
      - ["SNMP via snmp_exporter", "30 s", "5.77 Mbit/s"]
      - ["node_exporter", "15 s", "11.48 Mbit/s"]
      - ["node_exporter, fast job", "5 s", "20.06 Mbit/s"]
simulate:
  - caption: "The truth, from iperf3's receiver: 20.0 Mbit/s for 10 seconds."
    mark: {"a 20 Mbit/s burst, 10 s long": {"iperf3 (receiver)": info}}
  - caption: "SNMP, polled every 30 s: at best, the burst's bytes spread over 30 seconds. Its highest rate is under a third of the truth."
    mark: {"a 20 Mbit/s burst, 10 s long": {"SNMP via snmp_exporter": bad}}
  - caption: "node_exporter every 15 s: closer, but still spread over a gap longer than the burst."
    mark: {"a 20 Mbit/s burst, 10 s long": {"node_exporter": warn}}
  - caption: "Every 5 s: one interval fell wholly inside the burst, so it read the burst's real height."
    mark: {"a 20 Mbit/s burst, 10 s long": {"node_exporter, fast job": ok}}
  - caption: "In the end, only the pipeline that read faster than the burst lasted saw it. None of them says who sent it: that is a flow record's question."
```

```quiz
question: "Users report a few seconds of slowness every hour. SNMP polling every 5 minutes shows the uplink never above 40%. What does that tell you?"
choices:
  - text: "The uplink isn't the problem: it never passed 40%"
    why: "A 5-minute average spreads a few seconds of full load over 300 seconds. A short burst can fill the link and still read low."
  - text: "Not much about short bursts: you need a faster cadence, such as a gNMI sample stream, to see them"
    correct: true
    why: "A rate between two polls is the bytes divided by the gap. Only a reading shorter than the burst shows its real height."
  - text: "SNMP counters are wrong on that router"
    why: "The counters can be exact; it's the 5-minute gap between readings that hides the burst."
```

```quiz
question: "The uplink does fill up in those bursts. Which signal tells you which hosts sent the traffic?"
choices:
  - text: "gNMI on the interface's `in-octets`, sampled every second"
    why: "It shows how much, at a fine cadence, but an interface counter has no addresses in it."
  - text: "Flow records from the router, such as IPFIX"
    correct: true
    why: "A flow record counts packets that share a key, such as addresses and ports: who talked to whom, and how much."
  - text: "SNMP traps from the router"
    why: "Traps report events, such as a link going down. They don't describe the traffic."
```

## Streaming push against scraped pull

FRR has no gNMI server. In this module's labs, the FRR routers reach the same Prometheus through two exporters that are already in PYITE's FRR image:

- **`node_exporter` 1.8.0** turns the Linux kernel's interface counters into metrics (`node_network_receive_bytes_total`, `node_network_carrier_changes_total`), port 9100 ([node_exporter](https://github.com/prometheus/node_exporter)).
- **`frr_exporter` 1.12.0** turns FRR's protocol state into metrics, port 9342. It reads each FRR daemon's Unix socket in `/var/run/frr` at every scrape; its `--frr.vtysh` option uses vtysh, FRR's command line, instead, which its README calls "far slower". Its collectors for BGP, Open Shortest Path First (OSPF), Bidirectional Forwarding Detection (BFD) and routes are on by default ([frr_exporter](https://github.com/tynany/frr_exporter)).

Here is one scrape of `frr_exporter` on r1 in `tel-events-frr`, 3 seconds after r1's link to r2 was taken down, from a dispatch capture:

```show
title: One scrape of frr_exporter
text: "frr_exporter 1.12.0 on FRR 10.4.1, asked for its page once. r1's link to its BGP neighbor 10.0.12.1 is down; its session to 10.0.13.1 is up."
simplifies: "Some of the page's lines, picked with grep; the afi, local_as, safi and vrf labels are cut to …. The second step's grep -E also matched collector_up and the BGP scrape duration, shown in step 3."
scene: {type: terminal, host: "r1", prompt: "#", from: "tel-events-frr dispatch capture 20261224-181721 (Yoga), r1 eth2 down, Dec 24"}
simulate:
  - caption: "The page explains its own numbers: peer state is a gauge, 1 for Established, 0 for Down, 2 for administratively down."
    run:
      cmd: "wget -qO- http://10.255.0.1:9342/metrics | grep frr_bgp_peer_state"
      out: |
        # HELP frr_bgp_peer_state State of the peer (2 = Administratively Down, 1 = Established, 0 = Down).
        # TYPE frr_bgp_peer_state gauge
        frr_bgp_peer_state{…,peer="10.0.12.1",peer_as="65002",…} 0
        frr_bgp_peer_state{…,peer="10.0.13.1",peer_as="65003",…} 1
      hl: {"65002\",…} 0": bad}
  - caption: "No timestamp after the value. The exposition format allows one, but this page has none, so Prometheus stamps each sample with its own scrape time."
    run:
      cmd: "wget -qO- http://10.255.0.1:9342/metrics | grep -E '…uptime_seconds|collector_up|…'"
      out: |
        frr_bgp_peer_uptime_seconds{…,peer="10.0.12.1",peer_as="65002",…} 3
        frr_bgp_peer_uptime_seconds{…,peer="10.0.13.1",peer_as="65003",…} 800
      hl: {"65003\",…} 800": info}
  - caption: "The exporter reports on itself too: which collectors worked on this scrape, and how long each took."
    run:
      out: |
        frr_collector_up{collector="bfd"} 0
        frr_collector_up{collector="bgp"} 1
        frr_collector_up{collector="ospf"} 0
        frr_collector_up{collector="route"} 1
        frr_collector_up{collector="status"} 1
        frr_scrape_duration_seconds{collector="bgp"} 0.002182125
      hl: {"frr_collector_up{collector=\"ospf\"} 0": warn}
  - caption: "ospf is 0 because this router runs no ospfd: in tel-pipeline-frr's capture the exporter logs that it couldn't open /var/run/frr/ospfd.vty. A failed collector is a metric, not a missing page."
    run:
      hl: {"ospf": warn}
```

The BGP collector took about 2 milliseconds here, on a router with one neighbor and no routes. Every scrape repeats that work, and the README warns that some options, such as counting advertised prefixes, run one FRR command per neighbor, one after another. That's the cost of pull on FRR: each scrape is work the router does when Prometheus asks, whether or not anything changed.

Side by side with SR Linux's gNMI (a **flap** is a link or a session that goes down and comes back):

| | SR Linux, gNMI | FRR, scraped exporters |
|---|---|---|
| Who starts | collector subscribes, router pushes | Prometheus pulls each scrape |
| Cadence | sample interval, or on change | the scrape interval only |
| State changes | pushed on change | seen at the next scrape |
| Paths | YANG paths, native or OpenConfig | metric names the exporter chose |
| Timestamps | the router's, in nanoseconds | Prometheus's scrape time |
| Flap between two scrapes | two updates, down and up | can be missed |
| Router's work | encode and send each update | answer each scrape |

Four things are missing on FRR, and the labs say so each time:

- **No on-change.** A state change is seen at the next scrape at the earliest. With a 15-second scrape, a BGP neighbor that goes down is noticed up to 15 seconds later, plus whatever the alert rule waits.
- **No YANG paths and no subscriptions.** You get what the exporter's authors chose to publish, under their names. A value they don't publish needs a different tool: in this module, node_exporter's textfile collector, which serves metrics from a file, fed by a vtysh JSON scrape, the method `auto-observability-exporter` teaches.
- **No router timestamps.** Each sample carries the time Prometheus started the scrape, as `auto-telemetry-frr` showed. Jitter on the collector or the network ends up in your rates.
- **A short flap between two scrapes can be missed.** A gauge such as `frr_bgp_peer_state` reads 1 at both scrapes if the session went down and came back in between. Counters keep some evidence: `node_network_carrier_changes_total` goes up when the link flaps, and a peer's uptime starting again from a small number says the session was reset. Neither says when, or for how long.

```show
title: A flap between two scrapes
text: "The r1–srl1 link drops for two seconds. srl1 streams on change; r1 is scraped every 15 seconds."
simplifies: "Times made to show the idea; tel-lab-events measures the real ones from a link pull to the page."
stage:
  nodes:
    srl1: {at: [130, 110], label: srl1}
    r1: {at: [430, 110], label: r1}
    col: {at: [280, 290], kind: server, label: collector}
  links: [{srl1-r1: link}, srl1-col, r1-col]
tables:
  "what the collector has":
    columns: [time, "srl1 (gNMI)", "r1 (scrape)"]
    rows:
      - ["0 s", "up", "Established (1)"]
simulate:
  - caption: "0 s: a scrape of r1 finds the session Established. srl1's on-change stream is quiet: nothing has changed."
    send:
      - {path: [col, r1], label: "scrape", color: "#868e96"}
      - {path: [r1, col], label: "peer_state 1", color: "#2b8a3e", at: 0.5}
  - caption: "4 s: the link drops. srl1 pushes the change at once, with its own timestamp. r1 knows too, but nobody is asking it."
    links: {srl1:r1: down}
    send:
      - {path: [srl1, col], label: "oper-state down", color: "#c92a2a"}
    tables: {"what the collector has": {set: [["4 s", "down (srl1's time)", "—"]]}}
  - caption: "6 s: the link is back, and srl1 pushes that too. The collector has both edges of the flap, two seconds apart."
    send:
      - {path: [srl1, col], label: "oper-state up", color: "#2b8a3e"}
    tables: {"what the collector has": {set: [["6 s", "up (srl1's time)", "—"]]}}
  - caption: "15 s: the next scrape of r1. If BGP held on, or came back already, it reads Established again. Pull's history says nothing happened."
    send:
      - {path: [col, r1], label: "scrape", color: "#868e96"}
      - {path: [r1, col], label: "peer_state 1", color: "#2b8a3e", at: 0.5}
    tables: {"what the collector has": {set: [["15 s", "up", "Established (1)"]]}}
```

What fills the gap on FRR is the same as on any router without streaming telemetry: signals that the router pushes itself.

- **BMP** for BGP. FRR's `bgpd` sends Peer Down and Peer Up as they happen, with the reason, and the per-peer header carries the router's own time (RFC 7854 §4.2). `auto-telemetry-frr` catches a 2-second flap this way, and `inet-bmp-monitoring` takes the protocol apart.
- **Syslog** for everything else: FRR logs a neighbor going down as it happens, and the `obs-logs` module carries those lines to a store you can search and alert on.

Why did Prometheus choose pull in the first place? Its frequently asked questions give three reasons: you can start extra monitoring instances when you need them, for instance on a laptop while developing changes; you can tell more easily and reliably whether a target is down; and you can open a target's page in a browser to check its health. It also says pull is only "slightly better" than push and shouldn't be a major point in choosing a monitoring system, and offers the Pushgateway for jobs that must push ([Prometheus: frequently asked questions](https://prometheus.io/docs/introduction/faq/), "Why do you pull rather than push?").

Pull has one thing push lacks: a target that stops answering is noticed at once, because Prometheus writes `up = 0` for it. A quiet gNMI stream needs a heartbeat to tell "nothing changed" from "the stream is dead". Many networks run both, for that reason.

```quiz
question: "r1 is scraped every 15 seconds. Its BGP session to 10.0.12.1 goes down and comes back up within 5 seconds, between two scrapes. What does Prometheus show?"
choices:
  - text: "`frr_bgp_peer_state` drops to 0 for one sample"
    why: "Neither scrape saw it down: both read 1. A gauge only holds the value at the moment it's read."
  - text: "`frr_bgp_peer_state` stays at 1, but the peer's uptime restarts from a small number"
    correct: true
    why: "The gauge misses the flap; `frr_bgp_peer_uptime_seconds` falling back says the session was reset, not when or for how long."
  - text: "`up` goes to 0 for r1's frr_exporter job"
    why: "`up` says whether the scrape worked. The exporter answered both scrapes, so `up` stays 1."
```

```quiz
question: "A gNMI stream from srl1 has been silent for ten minutes, with no heartbeat. What can you conclude?"
choices:
  - text: "Nothing changed on srl1"
    why: "That's one possibility. Without a heartbeat, a dead stream looks exactly the same."
  - text: "The stream is dead"
    why: "Also only one possibility: an on-change stream is quiet by design when nothing changes."
  - text: "You can't tell the two apart; a heartbeat, or a check on the collector's connection, would"
    correct: true
    why: "A heartbeat re-sends values at a known rhythm. Pull has this built in: a target that doesn't answer gets `up = 0`."
```

## Summary

- With dial-in the collector opens the connection to each router; with dial-out the router opens it, which gets through a firewall that allows only outgoing connections. Either way, gnmic sends the Subscribe and the router answers it.
- JSON_IETF is readable and sends a whole container in one update; PROTO sends each leaf as a small binary value, but each leaf's path travels with it unless a prefix carries the common part once.
- An OpenConfig path is the same on every vendor that implements the model, and a native path reaches everything the router has. Write the origin on every path, because routers differ in what they assume without one.
- Cardinality is how many series exist, and cadence is how often each one gets a sample. A faster cadence multiplies samples and disk, never series.
- More leaves, more targets or keys, and labels whose value changes are what multiply series.
- A collector subscribes, processes and outputs, in that order; a leaf dropped in processing never becomes a series.
- Prometheus stores what it finds at each scrape, so the last hop is pull even for streamed data, and by default the sample carries the scrape time, not the router's.
- FRR scraped through exporters has no on-change updates, no subscriptions and no router timestamps, and a short flap between two scrapes can be missed. Signals the router pushes itself, BMP and syslog, fill that gap.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Target | The device that answers gNMI requests; the program that asks is the client | Concepts for this lesson |
| Dial-in | The collector opens the connection to the router | Dial-in and dial-out |
| Dial-out | The router opens the connection to the collector | Dial-in and dial-out |
| Encoding | How a value is written inside a gNMI message | Encodings, and what they cost |
| Prefix | The common part of the paths in a notification, sent once | Encodings, and what they cost |
| Origin | The field that says which family of models a path belongs to | OpenConfig against native paths |
| Series | One metric name with one exact set of labels | Cadence against cardinality |
| Cardinality | How many series exist | Cadence against cardinality |
| Cadence | How often a value is sent or collected | Cadence against cardinality |
| Event processor | A step in gnmic that changes, drops or renames events before they are output | A collector's three stages |
| Expiration | How long a metric stays in gnmic's cache without an update, 60 seconds by default | Where the stream is stored |
| Exporter | A small program that turns a device's state into a page Prometheus scrapes | Streaming push against scraped pull |

## Check your understanding

1. srl2 sits in a branch behind a firewall that allows only outgoing connections. What changes if you move it from dial-in to dial-out, and what stays the same in the gNMI exchange?
2. A colleague says `PROTO` is "always better" than `JSON_IETF`. Give one way it's better, and one thing you give up.
3. A collector subscribes to `/interface[name=*]/statistics/in-octets` on SR Linux without an origin, and on another vendor's router that follows the gNMI specification's default. Which models does each answer from, and how do you avoid the surprise?
4. You halve the sample interval of every subscription. Does the number of series in Prometheus change? What about the disk used per day?
5. gnmic writes to its Prometheus output with `export-timestamps` off, and Prometheus scrapes it every 15 seconds. Whose timestamps does Prometheus store, and how many values does it keep from a 1-second sample?
6. A BGP session on an FRR router flaps for three seconds between two scrapes. What does `frr_bgp_peer_state` show, which metric might still give it away, and which signal tells you exactly when it happened?

## Where you'll see this

- `tel-lab-pipeline`: a gnmic file for two targets with a Prometheus output, processors that drop and rename, and the series count with and without them.
- `tel-lab-compare`: one interface counter from SNMP, node_exporter on FRR and gNMI, and a 10-second burst.
- `tel-lab-events`: on-change state turned into an alert, and the time from a link pull to the page, against the same alert on `frr_exporter`.
- `tel-troubleshooting`: gaps in a graph, a path that returns nothing, and a series count that doubled overnight.

## Implementation notes

- **How `frr_exporter` reads FRR.** By default it opens each daemon's socket in `/var/run/frr`, not vtysh: the throwaway run logged `dial unix /var/run/frr/ospfd.vty` when ospfd wasn't running. The `--frr.vtysh` option switches to vtysh, which the README advises against.
- **gnmic's documentation is for its latest release.** PYITE's collector image has gnmic 0.49. The options named here (`export-timestamps`, `expiration`, `strings-as-labels`, `event-processors`) are from the current documentation; check `gnmic version` and the release notes if an option behaves differently.
- **Where this lesson's numbers come from.** Dispatch captures of the module's labs on Dec 24, 2026: `tel-lab-pipeline` (run 20261224-222855: srl1's `ethernet-1/2` at 13,919 octets and 149 packets, 144 samples per scrape of gnmic, 230 and 79 for r1's exporters) and `tel-compare-frr` (run 20261224-222926: the 10-second burst). The byte counts are worked from the protobuf and RFC 7951 rules, not measured on the wire.
- **SR Linux's encodings.** The 25.7 gNMI page is the Nokia page cited here; the labs run SR Linux 25.10. A target's Capabilities answer (`gnmic capabilities`, as in `auto-gnmi`) is the authority on what it supports.

## Reference

- [gNMI specification](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md): contributors, copyright and revision history (Introduction), §1 (one service for configuration and telemetry, proto3), §2.2.1 (timestamps in nanoseconds, signed int64), §2.2.2 (paths), §2.4.1 (prefixes, and their purpose), §2.3 (encodings: JSON, BYTES, PROTO, ASCII, JSON_IETF), §2.7.1 (origin defaults to `openconfig`), §3.1 (TLS, mutual authentication), §3.5.1.1 (the client initiates Subscribe), §3.5.1.5.2 (sample interval, `suppress_redundant`, `heartbeat_interval`)
- [gNMI authentication and encryption, v0.1.1](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-authentication.md), OpenConfig, July 26, 2019: telemetry authenticated per stream, not per message; Subscribe and Get for read-only users
- [gNMI/gNOI/ssh dial-out via grpctunnel](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmignoissh-dialout-grpctunnel.md), Carl Lebsack, OpenConfig: why a generic tunnel, target registration, encryption at both layers, its author (Dial-in and dial-out)
- [draft-openconfig-rtgwg-gnmi-spec](https://datatracker.ietf.org/doc/draft-openconfig-rtgwg-gnmi-spec/), IETF Datatracker: gNMI's individual Internet-Draft, its authors, last revision March 5, 2018, expired (Introduction)
- [OpenConfig: frequently asked questions](https://openconfig.net/docs/faqs/faq/): who started the working group, the problem it names, its relation to standards bodies (Introduction)
- J. Schoenwaelder, [RFC 3535: Overview of the 2002 IAB Network Management Workshop](https://www.rfc-editor.org/rfc/rfc3535.html), May 2003: §1 (SNMP's age), §4 (operators' observations on SNMP) (Introduction)
- Louis Ryan, [gRPC Motivation and Design Principles](https://grpc.io/blog/principles/), gRPC blog, September 8, 2015: Stubby, streaming, flow control; [About gRPC](https://grpc.io/about/): the March 2015 decision to open-source the next Stubby (What gNMI is built on, Introduction)
- [Protocol Buffers: overview](https://protobuf.dev/overview/): open-sourced in 2008, not compressed, not self-describing (Encodings, Introduction)
- [RFC 7493](https://www.rfc-editor.org/rfc/rfc7493.html): The I-JSON Message Format, §2.2 (numbers beyond IEEE 754 double precision as strings)
- Julius Volz and Björn Rabenstein, [Prometheus: Monitoring at SoundCloud](https://developers.soundcloud.com/blog/prometheus-monitoring-at-soundcloud), SoundCloud developers blog, January 26, 2015: why SoundCloud built it, labels (Cadence against cardinality)
- [Prometheus: overview](https://prometheus.io/docs/introduction/overview/): labels as key-value pairs, not for 100% accuracy such as per-request billing
- [Prometheus: instrumentation](https://prometheus.io/docs/practices/instrumentation/#do-not-overuse-labels): "Do not overuse labels", the cost of each label set
- [Prometheus: frequently asked questions](https://prometheus.io/docs/introduction/faq/): why pull rather than push, the Pushgateway
- [gNMI path conventions](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-path-conventions.md): `PathElem` names and keys, the `*` and `...` wildcards
- [gnmi.proto](https://github.com/openconfig/gnmi/blob/master/proto/gnmi/gnmi.proto): `TypedValue` (`uint_val` field 3, `json_ietf_val` field 11), `Path` and `PathElem`
- [RFC 7951](https://www.rfc-editor.org/rfc/rfc7951.html): JSON encoding of YANG data (§4 names, §5.4 lists, §6.1 64-bit numbers, and why: I-JSON)
- [Protocol Buffers: encoding](https://protobuf.dev/programming-guides/encoding/): varints, field numbers, length-delimited strings
- [OpenConfig](https://www.openconfig.net/) and its [public models](https://github.com/openconfig/public): `openconfig-interfaces`
- [SR Linux 25.7: gNMI](https://documentation.nokia.com/srlinux/25-7/books/system-mgmt/gnmi.html): encodings, subscription modes, origins and `system grpc-server yang-models`
- [gnmic](https://gnmic.openconfig.net/): [outputs](https://gnmic.openconfig.net/user_guide/outputs/output_intro/), [Prometheus output](https://gnmic.openconfig.net/user_guide/outputs/prometheus_output/), [Prometheus remote write](https://gnmic.openconfig.net/user_guide/outputs/prometheus_write_output/), [subscriptions](https://gnmic.openconfig.net/user_guide/subscriptions/), [event processors](https://gnmic.openconfig.net/user_guide/event_processors/intro/), [high availability](https://gnmic.openconfig.net/user_guide/HA/), [tunnel server](https://gnmic.openconfig.net/user_guide/tunnel_server/)
- [grpctunnel](https://github.com/openconfig/grpctunnel): the TCP-over-gRPC tunnel behind gnmic's dial-out
- [Prometheus: storage](https://prometheus.io/docs/prometheus/latest/storage/): 15-day default retention, 1-2 bytes per sample, remote write and read, and why: local storage is limited to one node
- [Prometheus: querying basics](https://prometheus.io/docs/prometheus/latest/querying/basics/): staleness, the 5-minute lookback, series with their own timestamps
- [Prometheus: metric and label naming](https://prometheus.io/docs/practices/naming/): labels and cardinality
- [Prometheus: exposition formats](https://prometheus.io/docs/instrumenting/exposition_formats/): the optional timestamp on a sample line, in milliseconds
- [frr_exporter](https://github.com/tynany/frr_exporter): collectors, socket and vtysh modes, port 9342
- [node_exporter](https://github.com/prometheus/node_exporter): Linux interface counters, port 9100
- [RFC 7854](https://www.rfc-editor.org/rfc/rfc7854.html): BMP (§3.2 who connects, §4.2 the per-peer timestamp)
- [RFC 3416](https://www.rfc-editor.org/rfc/rfc3416.html): SNMP's Get and GetBulk
- [RFC 7011](https://www.rfc-editor.org/rfc/rfc7011.html): IPFIX and its flow records
- [OpenConfig: participants](https://openconfig.net/about/participants/): the network operators in the working group (Introduction)
- [CNCF: Prometheus graduates](https://www.cncf.io/announcements/2018/08/09/prometheus-graduates/), August 9, 2018: the second CNCF project to graduate, after Kubernetes; what graduation requires (Introduction)
