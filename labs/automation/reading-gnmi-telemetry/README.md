# gNMI protocol, encodings, and streaming telemetry

## Introduction

**What this lesson is about.** A Yet Another Next Generation (YANG) data model gives a router a clean tree of named values. A program on another server still needs a reliable, encrypted way to read, write, and watch that tree over the network. This lesson explains the **gRPC Network Management Interface (gNMI)** from the wire up:

- its transport stack;
- its four Remote Procedure Calls (RPCs), the operations a program can call on the router;
- how values are encoded in JavaScript Object Notation (JSON);
- why `Set` is atomic (all or nothing) and idempotent (safe to repeat);
- how streaming telemetry replaces five-minute polling.

**Where the module's story stands.** `auto-primer` told how operators' complaints about
screen-scraping led to data models, and `auto-reading-yang-datastores` built the tree and its
datastores. This lesson is about the protocol that carries that tree between a router and a program.

**Where gNMI came from.** The first Part tells, with a card, how network operators rather than
vendors pushed for streaming. The people and dates behind that push: at the North American Network Operators' Group meeting in San
Francisco in 2015, Anees Shaikh and Joshua George of Google described the state of things and
proposed publish and subscribe for monitoring. In March 2017 six Google engineers brought gNMI to
the Internet Engineering Task Force as a draft; the first Part's list of what streaming gains comes from their
slides. At the same operators' meeting in 2018 a Google talk was titled "SNMP is dead", and Google
ran streaming telemetry in production on devices from several vendors. The talks and the draft are
linked in the Reference section.

**Where this lesson fits.** It is the fourth lesson of the module *Model-driven operations and
telemetry*, after `auto-yang`. Its ideas are tried live in `auto-gnmi` (Get and Set) and
`auto-telemetry` (Subscribe); `auto-reading-config-as-code` then builds on both.

## Before you start

This lesson follows two others in this module: *Network automation basics*, and the reading on YANG
and datastores. From them it assumes the YANG tree and its paths, the flag that marks a node as
configuration or state, and the difference between the running configuration and live state. You
should also know that a Transmission Control Protocol (TCP) connection carries bytes reliably
between two programs, each reached at an address and port.

## Why a dedicated transport beats SSH

Secure Shell (SSH) was designed for a person at a keyboard, and scripts that use it inherit that. Each command opens a shell session or feeds lines into a pseudo-terminal. Prompts and banners are mixed in with the output. To notice a change, the script has to ask again and again.

That fits where SSH came from. Tatu Ylönen first published SSH on the Internet in July 1995, and his 1996 paper describes
it as a replacement for rsh, rlogin, rcp, rdist and telnet, with cryptographic authentication and
session encryption
([Ylönen, "SSH - Secure Login Connections over the Internet"](https://www.usenix.org/legacy/publications/library/proceedings/sec96/full_papers/ylonen/ylonen.ps)). Its job was a safe login for a person, and it does that job well; automation built on it inherits that person's terminal.

gNMI, defined by the OpenConfig working group, replaces the terminal with typed binary messages built for model-driven networking. Configuration and high-frequency telemetry share one encrypted connection, carried over Internet Protocol (IP) and Hypertext Transfer Protocol (HTTP) version 2.


```show
title: "A script on SSH, a client on gNMI"
text: "The same automation job, on a terminal built for people and on a transport built for programs."
simplifies: "Four properties from this section; the protocol stack is the next section."
scene:
  type: lanes
  lanes: [{ssh: SSH and the CLI}, {gnmi: gNMI}]
  slots: [{sess: session}, {out: what comes back}, {chg: noticing a change}, {cfg: config and telemetry}]
simulate:
  - caption: "SSH opens a shell or a pseudo-terminal per command. gNMI sends typed messages over one connection."
    pins: {now: sess}
    mark: {ssh.sess: {text: a shell for a person, tone: warn}, gnmi.sess: {text: typed RPCs, tone: ok}}
  - caption: "SSH returns text with prompts and banners mixed in, for a script to parse. gNMI returns values at YANG paths."
    pins: {now: out}
    mark: {ssh.out: {text: text to scrape, tone: warn}, gnmi.out: {text: values at paths, tone: ok}}
  - caption: "To notice a change, an SSH script logs in again and compares. gNMI's Subscribe has the router push it."
    pins: {now: chg}
    mark: {ssh.chg: {text: poll and compare, tone: warn}, gnmi.chg: {text: the router pushes, tone: ok}}
  - caption: "Configuration and high-rate telemetry share one encrypted gNMI connection."
    pins: {now: cfg}
    mark: {ssh.cfg: {text: separate tools, tone: muted}, gnmi.cfg: {text: one connection, tone: ok}}
```

The push came from network operators, not vendors. They had programmable control planes, but devices were still managed through vendor-specific Command-Line Interfaces (CLIs) and step-by-step configuration changes. For monitoring they proposed publish and subscribe: devices **stream** structured data to whoever subscribed, instead of waiting to be polled.

The engineers who wrote gNMI listed what streaming gains over the Simple Network Management Protocol (SNMP) poll: no single large request for all data, data sent as soon as it is available, and only the items that changed. **The decision: one service for both configuration and telemetry, with the device pushing data on a timer or on a change.**

```show
title: A poll, then a subscription
text: "How a collector learns about one interface, the SNMP way and the gNMI way (Google's gNMI slides, IETF 98 RTGWG, 2017; NANOG 73, 2018)."
simplifies: One collector, one router and one interface; real polls walk whole tables, and real subscriptions list many paths.
stage:
  nodes:
    nms: {at: [40, 120], kind: server, label: collector}
    rtr: {at: [460, 120], kind: router, label: router}
  links:
    - nms-rtr
simulate:
  - caption: "Polling: every interval the collector sends one large request for all the data it wants."
    send: [{from: nms, to: rtr, label: "poll: all counters, all state"}]
  - caption: "The router answers with every value, changed or not. Anything that came and went between two polls is never seen."
    send: [{from: rtr, to: nms, label: "every value, changed or not"}]
    ports: {nms:rtr: {text: blind in between, tone: warn}}
  - caption: "gNMI: the collector subscribes once, naming the paths and a mode: on a timer, or on a change (IETF 98 slides, 2017)."
    send: [{from: nms, to: rtr, label: "Subscribe: SAMPLE or ON_CHANGE"}]
    ports: {nms:rtr: null}
  - caption: "The router pushes data as soon as it is available, and only the items that changed."
    send: [{from: rtr, to: nms, label: "update: oper-status down", color: "#2b8a3e"}]
    ports: {rtr:nms: {text: pushes on change, tone: ok}}
  - caption: "Counters come on the sample timer over the same stream. By 2018 Google ran this in production across several vendors (NANOG 73)."
    send: [{from: rtr, to: nms, label: "update: counters (timer)", color: "#2b8a3e"}]
```

```quiz
question: "What does gNMI give a program that an SSH session to the CLI doesn't?"
choices:
  - text: "Typed messages with no prompts or banners to parse, and changes pushed instead of polled"
    correct: true
    why: "gRPC messages have a fixed structure, and Subscribe streams updates."
  - text: "Access to commands the CLI doesn't have"
    why: "Both reach the same YANG tree; the difference is how."
  - text: "Encryption, which SSH lacks"
    why: "SSH is encrypted too; gNMI's gain is structure and streaming."
```

## The gNMI protocol stack

Every gNMI message rides on a five-layer stack:

```mermaid
block-beta
  columns 1
  A["gNMI RPCs: Capabilities · Get · Set · Subscribe"]
  B["gRPC + Protocol Buffers (binary framing)"]
  C["HTTP/2 (multiplexed bidirectional streams)"]
  D["TLS (encryption + certificate authentication)"]
  E["TCP (commonly port 57400) / IP"]
```

Each layer solves a specific operational problem:

- **Transmission Control Protocol (TCP) and Transport Layer Security (TLS)**: TCP carries the session reliably, and TLS encrypts both credentials and payloads.
  - **Port.** SR Linux listens on TCP port `57400` by default. The Internet Assigned Numbers Authority (IANA) registered port `9339` for gNMI, and vendors differ.
  - **Certificate check.** In production, the client checks the router's X.509 certificate against a trusted Certificate Authority (CA), so an attacker on the management network can't intercept passwords. Skipping that check is safe only in isolated labs; turning TLS off sends credentials in clear text.
- **HTTP version 2 (HTTP/2)**: runs many independent requests and long-lived telemetry streams over one TCP and TLS connection. That means one handshake instead of one per request. A slow reply on one stream doesn't hold up the others at the HTTP level. (A lost TCP segment still delays every stream until it is resent, because they share one TCP connection.)
- **gRPC and Protocol Buffers**: define the exact binary messages (`GetRequest`, `SetRequest`, `SubscribeResponse`). A client in Go, Python, or Rust can talk to any compliant router with no text parsing.
- **gNMI**: maps four network management RPCs onto that gRPC service (OpenConfig gNMI specification §3).

Both middle layers came from Google (a fold below tells that story). The cost of a compact binary format is that nobody can read it on the wire without the schema, because only field numbers are sent, never names (the fold below shows how).

Put together, one gNMI request is a set of nested envelopes. The Protocol Buffers message is the
letter; gRPC puts a five-byte label on it; HTTP/2 carries it in a DATA frame on the stream it opened
for this call; TLS encrypts the frame into a record; TCP and IP deliver the record:

```figure
type: stack
title: "One GetRequest from a collector to r1, outermost header first"
layers:
  - {name: IPv4, bytes: 20, note: "collector → r1"}
  - {name: TCP, bytes: 20, note: "destination port 57400"}
  - {name: TLS record header, bytes: 5, about: "Content type, version, length (RFC 8446 §5.1); everything after it is encrypted"}
  - {name: HTTP/2 frame header, bytes: 9, group: "inside the encryption", about: "Length, type DATA, flags, stream identifier (RFC 9113 §4.1)"}
  - {name: gRPC message prefix, bytes: 5, group: "inside the encryption", highlight: true, about: "1-byte compressed flag, 4-byte message length"}
  - {name: GetRequest (Protocol Buffers), bytes: var, group: "inside the encryption", about: "Path elements, type, encoding"}
```

The HTTP/2 stream also needs a HEADERS frame before the DATA: it names the call as
`:path /gnmi.gNMI/Get` (the `gNMI` service in the `gnmi` package), with `content-type:
application/grpc` and any username and password as metadata. The gRPC prefix in front of every
message is just this:

```figure
type: header
title: "gRPC Length-Prefixed-Message (gRPC over HTTP/2 protocol)"
fields:
  - {name: Compressed-Flag, short: "C", bits: 8, value: 0, about: "1 if the message is compressed with the encoding named in the headers"}
  - {name: Message-Length, bits: 32, highlight: true, about: "Length of the message that follows, big-endian"}
  - {name: Message, bytes: var, about: "The Protocol Buffers bytes of GetRequest, SubscribeResponse, ..."}
```

The prefix is why a long Subscribe works: the stream stays open, and each new SubscribeResponse is
one more prefixed message on it. HTTP/2 DATA frames and gRPC messages don't have to line up; the
receiver uses the four-byte length to find where each message ends.

<details class="deeper"><summary>Going deeper: where gRPC and Protocol Buffers came from</summary>

Both came from Google. The company had used a single general-purpose
remote procedure call system, Stubby, to connect its microservices for over a decade. In March 2015
it decided to build the next version of Stubby and make it open source, and the result was gRPC
([About gRPC](https://grpc.io/about/)). Protocol Buffers is older still. Its first version,
"Proto1", was developed from early 2001 and grew features whenever someone needed them. The Protocol
Buffers project's own history page calls that version "a bit of a mess", and says the released
version 2 was a complete rewrite that kept most of the design
([Protocol Buffers, History](https://protobuf.dev/history/)).

</details>

<details class="deeper"><summary>Going deeper: how gnmi.proto can change without breaking older clients</summary>

`gnmi.proto` has changed many times since 2017, yet a collector built years ago can still talk to a
router built today. That is not luck. It comes from three rules of the Protocol Buffers wire format.

**Rule 1: names never cross the wire, only numbers.** Every field is sent as a **tag** followed by
its value. The tag is `(field_number << 3) | wire_type`: the field's number from the `.proto` file,
shifted left three bits, with a three-bit **wire type** in the low bits. The name `encoding` never
appears in the bytes; only "field 5" does. (`auto-gnmi` takes one real GetRequest apart byte by
byte in its "the GetRequest in bytes" fold.)

**Rule 2: every field says how long it is.** The wire type tells any parser how to find the end of
the value. Type 0 (`VARINT`) is a number that keeps going while each byte's top bit is set; 150, for
example, is the two bytes `96 01`. Type 2 (`LEN`) is followed by a length and then that many bytes;
strings and nested messages use it. Types 1 (`I64`) and 5 (`I32`) are fixed eight- and four-byte
values. So a parser that meets a field number it has never heard of can still step over it. The
Protocol Buffers encoding guide says this design "allows old parsers to skip over new fields they
don't understand". A router can add a field to a message, and an older collector ignores it
instead of failing.

Two smaller rules come from the same design. Fields may arrive in any order. And if a single
(non-repeated) number or string field appears twice, the parser keeps the last value it saw;
embedded messages that repeat are merged instead.

**Rule 3: a number, once used, is used forever.** Because only the number identifies a field, giving
an old number a new meaning would make old and new programs read the same bytes differently. The
Protocol Buffers language guide says a deleted field's number must be **reserved** so nobody reuses
it, because reuse "makes decoding wire-format messages ambiguous", with data corruption as one
result. `gnmi.proto` shows this history in plain sight:

- `Path` field 1, `element`, is deprecated. It carried each path element as a plain string. Its
  replacement is field 3, `elem`, the `PathElem` messages this lesson uses, with names and keys
  kept apart.
- `Notification` reserves field number 3 and the name `alias`. `SubscriptionList` reserves number 3
  and the name `use_aliases`. An older alias feature was removed, and its numbers can never come
  back with another meaning.
- In `TypedValue`, `float_val` (6) and `decimal_val` (7) are marked "Deprecated - use double_val",
  and `double_val` got a fresh number, 14.

**The trap: zero means "not set".** In proto3, the version `gnmi.proto` is written in, a plain
number field that holds zero is simply not sent, and after parsing there is "no way of telling"
whether the sender set it to zero or left it out. The first value of every enumeration must be 0
for the same reason. So the zero value of each gNMI enumeration is also its default:

| Enumeration | Value 0 | What a client gets if it leaves the field out |
|---|---|---|
| `GetRequest.DataType` | `ALL` | configuration and state merged |
| `Encoding` | `JSON` | plain JSON, the one encoding every target must support |
| `SubscriptionList.Mode` | `STREAM` | a long-lived subscription |
| `SubscriptionMode` | `TARGET_DEFINED` | the router picks sample or on-change per leaf |

That is why a GetRequest that names no type returns both configuration and state, and why
`auto-telemetry` reminds you that forgetting both modes still gives a working, target-defined stream.

</details>

<details class="deeper"><summary>Going deeper: authentication, authorization and what TLS protects</summary>

The gNMI specification (§3.1) requires TLS and forbids falling back to an unencrypted session;
implementations still offer an insecure mode for labs. Two separate questions are answered per call:

- **Who is the client?** Either by its X.509 certificate (mutual TLS, where the router checks the
  client's certificate as the client checks the router's) or by a username and password sent in the
  gRPC **metadata** (HTTP/2 headers) of every RPC. Without TLS those headers cross the network in
  clear text, which is why `--insecure` belongs only in a lab.
- **What may it do?** The router authorizes each RPC against the user's role, so a telemetry
  account can Subscribe but not Set. The gNMI authentication guidance has the device check the
  username against its usual authorization system, often the Terminal Access Controller Access-Control System Plus (TACACS+).

`--skip-verify` in a client keeps encryption but trusts any certificate, which defeats protection
against a man in the middle on the management network. In production, the router's certificate
is issued by a CA the collector trusts.

</details>

<details class="deeper"><summary>Going deeper: the gNMI server on SR Linux, line by line</summary>

Every layer of the stack above has to be switched on somewhere on the router. On SR Linux that is
one configuration object, a **gRPC server**, and the labs in this module set it up the same way.
Here is `r1`'s from `auto-gnmi` and `auto-telemetry`, one line per decision:

```text
set / system grpc-server default admin-state enable
set / system grpc-server default network-instance default
set / system grpc-server default port 57400
set / system grpc-server default services [ gnmi ]
set / system grpc-server default tls-profile clab-profile
```

- **`grpc-server default`** creates a server and names it `default`. A router can run more than one
  gRPC server, each with its own settings.
- **`admin-state enable`** turns it on.
- **`network-instance default`** says which routing table the server listens in. This is the
  decision people miss. SR Linux keeps management services per network instance, and containerlab
  already enables a server called `mgmt` in the `mgmt` instance. The lab's collector reaches `r1`
  over a data port (`ethernet-1/1`, `192.168.1.1`), which sits in `default` (`auto-gnmi`'s
  implementation notes explain this). Without this second
  server, nothing would answer on that address.
- **`port 57400`** is the TCP layer: the port the collector dials, as in `gnmic -a 192.168.1.1:57400`.
- **`services [ gnmi ]`** lists the gRPC services this server offers. Here it is gNMI alone.
- **`tls-profile clab-profile`** is the TLS layer: which certificate and key the server presents.
  `clab-profile` is the TLS profile that comes with the lab's SR Linux container. The lab's
  `gnmic` runs with `--skip-verify`, so it doesn't check that certificate against a trusted CA, which is acceptable only because the lab is isolated
  (see the authentication fold above).

When a gNMI client can't connect, walk the same list from the bottom of the stack: is the server
enabled, is it listening in the network instance your packets arrive in, on the port you dial,
offering `gnmi`, with a certificate your client accepts?

</details>

```show
title: Many gNMI calls share one TLS connection
text: "Task 3 of auto-telemetry: one gnmic process, two subscriptions to r1, as captured on the collector's link."
simplifies: "After the handshake every record is encrypted, so the RPC behind each record is matched by time to gnmic's events (both 14 ms apart); ACKs are left out."
scene:
  type: ladder
  parties: [{coll: "collector · gnmic"}, {r1: "r1 · gNMI :57400"}]
  from: "auto-telemetry Task 3, tshark on collector:eth1, gnmic 0.49.0"
simulate:
  - caption: "One TCP connection and one TLS 1.3 handshake, with ALPN h2. This is the only handshake in the whole 7-second run."
    send:
      - {from: coll, to: r1, label: "SYN · TCP 57400"}
      - {from: coll, to: r1, label: "hello, asks for HTTP/2 (ClientHello)", at: 0.4}
      - {from: r1, to: coll, label: "TLS 1.3 + certificate (ServerHello)", at: 0.8}
  - caption: "Two subscriptions (Subscribe RPCs), if-counters and if-state, leave half a millisecond apart, each on its own HTTP/2 stream of the same connection."
    send:
      - {from: coll, to: r1, label: "stream counters (Subscribe, 169 B)"}
      - {from: coll, to: r1, label: "stream link state (Subscribe, 172 B)", at: 0.4}
  - caption: "The replies interleave on the same connection: a counter sample (722 B), then 14 ms later the oper-state snapshot (157 B)."
    send:
      - {from: r1, to: coll, label: "counter sample (722 B)"}
      - {from: r1, to: coll, label: "link state: up (157 B)", at: 0.4}
  - caption: "Every 3.0 s another counter sample arrives on the open stream. if-state stays silent: nothing changed."
    send:
      - {from: r1, to: coll, label: "counters +3.0 s (609 B)"}
      - {from: r1, to: coll, label: "counters +6.0 s (609 B)", at: 0.5}
  - caption: "At 6.96 s the timeout stops gnmic, which closes the one connection. Separate gnmic commands, as in auto-gnmi, each open their own."
    send: [{from: coll, to: r1, label: "FIN"}]
```

```quiz
question: "Which layer lets a Subscribe stream and a Get run at the same time over one connection?"
choices:
  - text: "HTTP/2, which multiplexes independent streams over one TCP and TLS connection"
    correct: true
    why: "No new handshake per request, and no request blocks another."
  - text: "TLS"
    why: "TLS encrypts; it doesn't multiplex."
  - text: "Protocol Buffers"
    why: "Protocol Buffers define message formats, not how they share a connection."
```

## The four gNMI RPCs

| RPC | Spec section | Direction | Purpose |
|---|---|---|---|
| **`Capabilities`** | §3.2 | Unary (1 request → 1 reply) | Discover the target's gNMI version, supported encodings, and loaded YANG models |
| **`Get`** | §3.3 | Unary (1 request → 1 reply) | Fetch a point-in-time snapshot of one or more YANG paths |
| **`Set`** | §3.4 | Unary (1 request → 1 reply) | Modify configuration atomically (`delete`, `replace`, `update`) |
| **`Subscribe`** | §3.5 | Bidirectional stream | Receive continuous pushed telemetry updates, one-off snapshots, or on-demand polls |

<details class="deeper"><summary>Going deeper: four kinds of gRPC call, deadlines, and a Set that times out</summary>

gRPC offers four shapes of call, and gNMI uses two of them:

- **Unary**: one request, one reply, like calling a function. `Capabilities`, `Get` and `Set` are
  unary.
- **Server streaming**: one request, then many replies from the server.
- **Client streaming**: many requests from the client, then one reply.
- **Bidirectional streaming**: both sides send messages whenever they like. The gRPC documentation
  says "the two streams operate independently", and the order of messages in each stream is kept.

`Subscribe` is bidirectional because of `POLL` mode. After its first `SubscribeRequest`, a polling
collector keeps sending small `Poll` messages up the same call, and the router answers each one with
a fresh snapshot down it. A `STREAM` subscription barely uses the upward direction after the first
message, but the same RPC has to serve both. Because gRPC keeps message order within one call, the
updates for one subscription reach the collector in the order the router sent them. That is part of
what makes "snapshot, then `sync_response`, then live changes" a promise a collector can rely on.
(That middle message marks the end of the snapshot; the telemetry Part explains it.)

**Deadlines.** A gRPC client can say how long it is willing to wait. If the call isn't finished
by then, it ends with the status `DEADLINE_EXCEEDED` (code 4). For a `Get` of a large subtree this
is ordinary protection: a hung router doesn't hang your script. A `STREAM` subscription is meant
never to finish, so a deadline on it only decides when the stream gets cut off.

**Cancellation is not undo.** Either side can cancel a call at any time. The gRPC documentation
warns that "changes made before a cancellation are not rolled back", and the status code list
says `DEADLINE_EXCEEDED` "may be returned even if the operation has completed successfully" when
the operation changes state. Put those together for a `Set`: if your controller's deadline fires,
the router may have committed the change anyway. The controller is back in exactly the "lost
reply" case of the Set section below. The safe moves are the same: resend the same idempotent
`replace`, or `Get` the path and look.

</details>

### Capabilities and Get

A controller that manages routers from several vendors starts with **`Capabilities`**. The router (the gNMI **target**) replies with three things:

- its gNMI protocol version, for example `0.10.0`;
- a list of `ModelData` entries: each YANG module's name, organization, and revision date;
- the value encodings it supports, such as `JSON_IETF`, `PROTO`, and `ASCII`.

Once the client knows which models and encodings the router speaks, **`Get`** reads one or more paths. The request names a data type:

- **`CONFIG`**: only `config true` leaves, from the running configuration. Ask for a parent container, and its `config false` children are left out. On SR Linux, asking for a `config false` leaf itself (such as `oper-state`) fails with an `InvalidArgument` error (`auto-gnmi` shows it).
- **`STATE`**: the read-only `config false` leaves (link state, counters, learned neighbors).
- **`OPERATIONAL`**: only some of the read-only leaves. `gnmi.proto` describes them as values about processes or interactions running on the device (counters, neighbor tables), not read-only leaves that only echo configuration. Few tools use it.
- **`ALL`** (the default when the request names no type): configuration and state merged. That matches the `operational` (`state`) view of the Network Management Datastore Architecture (NMDA).

<details class="deeper"><summary>Going deeper: what a Get really looks like on the wire</summary>

gNMI messages are Protocol Buffers, so they have no text form on the wire, but tools print them in
"prototext". A Get for the loopback's IP version 4 (IPv4) configuration, as the client builds it:

```text
GetRequest {
  prefix { elem { name: "interface" key { key: "name" value: "lo0" } } }
  path   { elem { name: "subinterface" key { key: "index" value: "0" } }
           elem { name: "ipv4" } }
  type: CONFIG
  encoding: JSON_IETF
}
```

The path is a list of **PathElem**s, each a name plus a map of keys, never one string, so a key
value containing `/` or `]` (an interface called `ethernet-1/1`) needs no escaping. The **prefix**
is joined in front of every path in the request; a collector that asks for 40 leaves under one
interface sends the interface once. An optional **origin** names the family of models a path
belongs to (`openconfig`, or a vendor's native origin), and an optional **target** names a device
behind a proxy.

The answer is a GetResponse holding one **Notification** per path:

```text
Notification {
  timestamp: 1765051200123456789          # nanoseconds since 1970-01-01 UTC, signed 64-bit
  prefix { elem { name: "interface" key { key: "name" value: "lo0" } } }
  update {
    path { elem { name: "subinterface" key { key: "index" value: "0" } } elem { name: "ipv4" } }
    val  { json_ietf_val: "{\"address\":[{\"ip-prefix\":\"10.255.10.1/32\"}]}" }
  }
}
```

The value is a **TypedValue**: one of `string_val`, `int_val`, `uint_val`, `bool_val`,
`json_ietf_val`, `json_val`, `ascii_val`, and others. With `JSON_IETF`, a whole subtree travels as
one JSON document inside a single update; with `PROTO`, each leaf is its own typed update.

**Errors** come back as a gRPC status code and a text message, not as a reply message. The ones
you meet most: `InvalidArgument` (3: a bad path, value or encoding), `NotFound` (5),
`PermissionDenied` (7), `Unimplemented` (12: an RPC or mode the target doesn't support),
`Unavailable` (14: the server is down or unreachable) and `Unauthenticated` (16).

</details>

### How `JSON_IETF` encodes YANG trees (RFC 7951)

The most common gNMI encoding that people can read is **`JSON_IETF`**. Request for Comments (RFC) 7951, *JSON Encoding of Data Modeled with YANG*, defines it. Ladislav Lhotka wrote it, and it was published in August 2016. It was needed because the YANG 1.1 specification defines only an Extensible Markup Language (XML) encoding of data trees, while other protocols wanted to carry the same modeled data as JSON ([RFC 7951 §1](https://www.rfc-editor.org/rfc/rfc7951.html#section-1)). Three of its rules surprise most first-timers reading gNMI output:

1. **64-bit integers are JSON strings** (RFC 7951 §6.1). JavaScript numbers lose precision above 2^53. So YANG `int64` and `uint64` counters, such as `in-packets: "14"` and `in-octets: "1362"`, are sent as quoted strings, not bare numbers.
2. **YANG lists are JSON arrays** (RFC 7951 §5.4). Even if an interface has only one IP version 4 (IPv4) address, `address` is encoded as `[{"ip-prefix": "10.255.10.1/32"}]`, never as a bare object.
3. **Module prefixes keep names apart** (RFC 7951 §4). Where a path or payload crosses into another YANG module, the name carries a `module-name:` prefix (such as `srl_nokia-interfaces:interface`). Child nodes from the same module have no prefix.

<details class="deeper"><summary>Going deeper: five encodings, and why plain JSON is the floor</summary>

The `Encoding` field in a request tells the target how to write values back. `gnmi.proto` lists
five, numbered 0 to 4, and the specification (§2.3) gives each a different promise:

| Encoding | What the specification promises |
|---|---|
| `JSON` (0) | Valid JSON, "but no additional constraints are placed upon it" |
| `BYTES` (1) | A byte sequence "whose semantics is opaque to the protocol" |
| `PROTO` (2) | Each value as a typed `TypedValue`, using the primitive types (`int_val`, `string_val`, ...) |
| `ASCII` (3) | Text whose format "must be established out-of-band" |
| `JSON_IETF` (4) | JSON that follows RFC 7951's rules: module prefixes, lists as arrays, 64-bit numbers as strings |

Three rules tie them together:

- **JSON is the minimum.** Both client and target must support `JSON`. It is also value 0, so a
  request that names no encoding gets `JSON` (see the Protocol Buffers fold above).
- **Unsupported means `Unimplemented`.** A target asked for an encoding it doesn't support must
  answer with the gRPC status `Unimplemented` (code 12), not quietly pick another one. That is why
  a careful client reads the encodings in the `Capabilities` reply first.
- **No mixing.** The specification doesn't allow `JSON` and `JSON_IETF` to be mixed.

**Real routers bend the floor.** `auto-gnmi`'s implementation notes record what SR Linux 25.10
advertises: `JSON_IETF`, `PROTO` and `ASCII`, plus several Nokia-specific encoding numbers, but not
plain `JSON` or `BYTES`. So a client that leaves the encoding at its default, `JSON`, is asking for
something this router doesn't list. That is why the `Get` commands in `auto-gnmi` pass
`--encoding json_ietf`, and why the `Capabilities` reply is worth reading before anything else.

Why does `JSON_IETF` exist when `JSON` is already there? Because "no additional constraints" means
each vendor's JSON can differ in exactly the places that hurt: is a counter a number or a string,
is a one-entry list an array or an object, are names qualified by module? `JSON_IETF` fixes all
three by pointing at RFC 7951, so the same parser works on every router. You can see the module
rule in `auto-telemetry`: its collector file sets `encoding: json_ietf`, and every value name
arrives as `/srl_nokia-interfaces:interface/statistics/...`.

`PROTO` is the other end of the trade. Each leaf travels as its own typed update, with no JSON text
to build or parse, so it is the natural choice when the collector is a program and nobody reads the
raw stream. `ASCII` is the loosest of all: the specification leaves its format to "out-of-band"
agreement, so a parser written for one vendor's text has no promise of working on another's.

</details>


```show
title: "Capabilities first, then Get, from ctrl to r1"
text: "gnmic on ctrl in auto-gnmi: what r1 supports, then one path read as STATE and as CONFIG."
simplifies: "Output from the lab, cut to the lines discussed; the model list's 294 entries are cut to two."
scene: {type: terminal, host: "ctrl", prompt: "#", from: "auto-gnmi, gnmic against SR Linux r1 (lab output)"}
simulate:
  - caption: "Capabilities: the gNMI version, the YANG models r1 has loaded, and the encodings it accepts."
    run:
      cmd: gnmic -a 192.168.1.1:57400 ... capabilities
      out: |
        gNMI version: 0.10.0
        supported models:
          - urn:ietf:params:xml:ns:yang:ietf-yang-library:ietf-yang-library, ..., 2019-01-04
        ...
        supported encodings:
          - JSON_IETF
          - PROTO
      hl: {"gNMI version: 0.10.0": info, "JSON_IETF": ok}
  - caption: "Get with type STATE reads a config false leaf: ethernet-1/2's oper-state, with a nanosecond timestamp from r1's clock."
    run:
      cmd: gnmic ... get --encoding json_ietf --type state --path "/interface[name=ethernet-1/2]/oper-state"
      out: |
        "timestamp": 1796793281170818190,
        "Path": "srl_nokia-interfaces:interface[name=ethernet-1/2]/oper-state",
          "srl_nokia-interfaces:interface/oper-state": "up"
      hl: {'"up"': ok}
  - caption: "The same path with type CONFIG: oper-state isn't a configuration leaf, so r1 answers with a gRPC status, InvalidArgument, not a reply message."
    run:
      cmd: gnmic ... get --encoding json_ietf --type config --path "/interface[name=ethernet-1/2]/oper-state"
      out: |
        rpc error: code = InvalidArgument desc = Path not valid - unknown element 'oper-state'.
      hl: {"InvalidArgument": bad}
```

```quiz
question: "Why is in-octets: \"1362\" a string in JSON_IETF?"
choices:
  - text: "64-bit integers are encoded as strings so JavaScript-style parsers can't lose precision"
    correct: true
    why: "RFC 7951 §6.1: numbers above 2^53 would round as doubles."
  - text: "The router sends every value as a string"
    why: "Smaller integers and booleans are plain JSON values."
  - text: "Because counters are config false"
    why: "config false has nothing to do with encoding."
```

```quiz
question: "An interface has one IPv4 address. How does JSON_IETF encode address?"
choices:
  - text: "As an array with one object, because YANG lists are always JSON arrays"
    correct: true
    why: "RFC 7951 §5.4 keeps the shape the same however many entries there are."
  - text: "As a bare object, since there is only one"
    why: "That would change shape with the number of entries and break programs."
  - text: "As a string"
    why: "The entry has keyed fields, so it's an object inside an array."
```

## Atomic Set: delete, replace, update, and idempotence

A single gNMI **`SetRequest`** can hold three lists of operations: `delete`, `replace`, and `update` (gNMI specification §3.4.1). Whatever order the client lists them in, the target **must** apply them in one fixed order, inside one atomic transaction (§3.4 and §3.4.3):

```mermaid
flowchart LR
  REQ["SetRequest<br/>(one RPC)"] --> D["1. delete<br/>(remove paths)"]
  D --> R["2. replace<br/>(overwrite subtrees)"]
  R --> U["3. update<br/>(merge leaves)"]
  U --> V{"YANG schema<br/>valid?"}
  V -->|no| RB["Rollback entire Set<br/>return gRPC error"]
  V -->|yes| OK["Commit atomically<br/>return SetResponse"]
```

### Worked example: update versus replace

Say loopback `lo0.0` holds two IPv4 addresses: `10.255.10.1/32` (intended) and `10.255.99.1/32` (left behind by a manual test). Your controller sends a `SetRequest` carrying only `10.255.10.1/32` under `/interface[name=lo0]/subinterface[index=0]/ipv4`:

- As an **`update`**, gNMI merges your payload into the existing tree. `10.255.10.1/32` is already there, and `10.255.99.1/32` is not touched. The stale address survives.
- As a **`replace`**, gNMI makes that subtree match your payload **exactly**. Anything not in your JSON, `10.255.99.1/32` included, is deleted in the same transaction.

The catch with `replace` is **scope**: how high in the tree the path points. Replacing `/interface[name=lo0]/subinterface[index=0]/ipv4` removes stale IPv4 addresses and leaves the interface's description alone. Replacing `/interface[name=lo0]` without `description` or `admin-state` in the payload wipes those out too.

### Idempotence: safe retries on an unreliable network

Say a controller sends a `SetRequest`, the router commits it, and the reply is lost in a brief network blip. The controller doesn't know whether the change landed.

YANG paths are keyed, and `replace` states the whole desired subtree. So gNMI `Set` is naturally **idempotent**: sending the same `SetRequest` once, twice, or ten times leaves the router in the same end state, with no duplicate entries. (Whether the router briefly re-applies the unchanged nodes is up to the implementation; see the fold below.) The controller can simply retry.

<details class="deeper"><summary>Going deeper: union_replace, list replace rules and what "idempotent" doesn't promise</summary>

**Replacing a list.** The specification (§3.4.4) says that when a replace names a node that is a
collection (a YANG list), every entry not in the payload is removed; an update to a list only adds
or changes entries. That is the rule your stale `10.255.99.1/32` falls under.

**union_replace.** A newer operation (specification §3.4.1 and §3.4.4) lets a client send a full
configuration that mixes Command-Line Interface (CLI) text and model data. The target merges the
two and applies them as one replace. A request that uses it may contain no delete, replace or update. It exists because few
devices model every feature, so "replace the whole config" otherwise needs both forms.

**What idempotence doesn't cover.** Sending the same replace twice leaves the same configuration,
but it isn't free. Each Set is still a commit: the router validates it and records it. Whether a
target skips nodes whose value didn't change, or re-applies them, is implementation behavior that
the specification doesn't fix. Measure your platform before building a controller that resends its
whole intent every minute. An `update` that appends to a leaf-list is idempotent too, and so is a
`delete` of something already gone (§3.4.6 says such a delete is silently accepted). A request that
creates a list entry with a generated key is not.

</details>

```show
title: A lost reply, a safe retry
text: "A controller's replace lands on r1, but suppose the reply never arrives."
simplifies: "In the run no reply was lost: the drop is drawn, and the retry is the real second, identical Set. One path, /interface[name=lo0]/subinterface[index=0]/ipv4."
scene:
  type: ladder
  parties: [{ctrl: "controller · gnmic"}, {r1: "r1 · SR Linux"}]
  from: "auto-gnmi (throwaway run), gnmic 0.49.0 Set and Get against SR Linux r1"
simulate:
  - caption: "The controller sends a replace with only 10.255.10.1/32. r1 commits it as one transaction, and the stale 10.255.99.1/32 goes."
    send:
      - from: ctrl
        to: r1
        label: "overwrite (SetRequest, replace)"
        pdu: {proto: gNMI SetRequest, replace: "…/subinterface[index=0]/ipv4", Value: "address [10.255.10.1/32]"}
    mark: {r1: "lo0.0: 10.255.10.1/32"}
  - caption: "The SetResponse (REPLACE, timestamp …178097709188) is lost on the way. The controller can't tell whether the change landed."
    send: [{from: r1, to: ctrl, label: "done (SetResponse, REPLACE)", drop: "lost"}]
  - caption: "It sends the very same request again. The keyed path and replace give the same result, so r1 answers REPLACE again with a new timestamp."
    send:
      - {from: ctrl, to: r1, label: "again (retry)"}
      - from: r1
        to: ctrl
        label: "done (SetResponse, REPLACE)"
        at: 0.5
        pdu: {proto: gNMI SetResponse, operation: REPLACE, path: "interface[name=lo0]/…/ipv4", timestamp: "1797703178207496647"}
  - caption: "A Get confirms the end state is what the first Set made: one address, 10.255.10.1/32."
    send:
      - {from: ctrl, to: r1, label: "Get …/ipv4/address"}
      - {from: r1, to: ctrl, label: "address: [10.255.10.1/32]", at: 0.5}
    mark: {ctrl: {text: "state confirmed", tone: ok}}
```

```quiz
question: "One SetRequest lists update first and delete last. In what order does the router apply them?"
choices:
  - text: "delete, then replace, then update, in one atomic transaction, whatever order the client used"
    correct: true
    why: "The gNMI spec fixes the order so the result is deterministic."
  - text: "In the order the client listed them"
    why: "The spec requires a fixed order regardless of the request's layout."
  - text: "Each as its own transaction"
    why: "One SetRequest is one transaction."
```

```quiz
question: "You replace /interface[name=lo0] sending only an IPv4 address. What else happens?"
choices:
  - text: "The description and other omitted leaves are removed or reset to defaults"
    correct: true
    why: "Replace makes the whole path match the payload, so choose a narrow scope."
  - text: "Nothing else; replace only affects the leaves you send"
    why: "That's update; replace removes everything you didn't send under the path."
  - text: "The router rejects it as too broad"
    why: "It's valid; it just does more than you meant."
```

## Streaming telemetry: why polling misses events

Traditional monitoring relies on **polling**. Every five minutes, a server asks each router for its values, with the Simple Network Management Protocol (SNMP) or CLI scripts. Think of checking a patient's heart rate once every five minutes. You miss every brief arrhythmia in between, and a ten-second spike is averaged flat across three hundred seconds.

**Streaming telemetry** (gNMI **`Subscribe`**, specification §3.5) turns this round. The collector opens one long-lived HTTP/2 stream and tells the router which YANG paths it cares about. The router then **pushes** updates from its state tree as events happen or timers fire.

### SubscriptionList modes and Stream modes

A `SubscribeRequest` sets two levels of mode (gNMI spec §3.5.1.2 and §3.5.1.5):

1. **List mode** (for the whole subscription):
   - **`ONCE`**: send one complete snapshot of every requested path, then `sync_response` (a marker meaning "snapshot complete"), then close the stream. Useful for large state dumps without `Get` size limits.
   - **`POLL`**: keep the stream open and send a fresh snapshot only when the collector sends an explicit `Poll` message.
   - **`STREAM`**: keep the stream open indefinitely and push updates continuously.
2. **Stream mode** (per path inside a `STREAM` subscription):
   - **`SAMPLE`**: push the current value every `sample_interval` (for example, every 2 s or 10 s), whether it changed or not. Built for **counters** (`in-packets`, `in-octets`, `out-discarded-packets`) that change on every packet.
   - **`ON_CHANGE`**: push an initial snapshot and `sync_response`, then stay silent until the leaf's value changes. The router pushes the new value as soon as it notices. Built for **state** (`oper-state`, Border Gateway Protocol (BGP) `session-state`).
   - **`TARGET_DEFINED`**: let the router pick the right mode per leaf — `ON_CHANGE` for state leaves and `SAMPLE` for counters.

<details class="deeper"><summary>Going deeper: sample intervals, suppress_redundant and heartbeats</summary>

The specification (§3.5.1.5.2) pins down the details a collector depends on:

- **`sample_interval` is in nanoseconds**, an unsigned 64-bit number: 10 seconds is
  `10000000000`. A target that can't sample that fast must refuse the subscription with
  `InvalidArgument`, not quietly slow down. An interval of 0 asks for the fastest rate the target
  supports.
- **`suppress_redundant`** on a `SAMPLE` subscription tells the target not to send a leaf whose
  value hasn't changed since the last update. It works per leaf: subscribe to `/a/b`, and if only
  leaf `c` under it changed, only `c` is sent, not its unchanged sibling `d`.
- **`heartbeat_interval`** forces a re-send even when nothing changed: once per heartbeat for an
  `ON_CHANGE` subscription, or despite `suppress_redundant` for a sampled one. It is what makes a
  quiet stream distinguishable from a dead one (see "What goes wrong" below).
- **`TARGET_DEFINED`** leaves the interval to the target as well: a request that gives a
  `sample_interval` with this mode should be refused.

An `ON_CHANGE` subscription must start with updates for every matching path, which is the snapshot
that `sync_response` closes. When something disappears (an interface deleted, a BGP neighbor
removed), the router reports it in the notification's **delete** list rather than as a final value
(specification §2.1).

</details>

<details class="deeper"><summary>Going deeper: ONCE and POLL next to Get, updates_only, and use_models</summary>

`ONCE` and `POLL` can look like a `Get` in disguise. They differ in ways that matter once you run
them against a real fleet.

**`ONCE`.** The target sends updates for every requested path, then a `SubscribeResponse` with
`sync_response` set to true, and then the RPC closes (specification §3.5.1.5.1). The result is the
same snapshot a `Get` would give, but delivered as a stream of notifications instead of one large
reply. That is why the main text calls it useful for big state dumps. And because it is a
`Subscribe`, the collector can feed the result through the same parser it uses for live telemetry.

**`POLL`.** The stream stays open, and each `Poll` message from the collector makes the target
"generate updates for all the corresponding paths" (§3.5.1.5.3). The collector, not a timer on the
router, decides when to ask. It is polling, but on a connection, a TLS session and a subscription
that are already set up, so each poll costs one small message instead of a new login.

**`updates_only`** (§3.5.1.2) tells the target not to send the current state at the start. The
stream begins with `sync_response` alone. A `SAMPLE` subscription's first update then arrives at
the next sample. For `POLL`, the target sends only `sync_response` and then waits for polls. It
fits a collector that already has a current picture, for example one that just restarted from a
database. It is wrong for a collector that starts empty, because a quiet leaf would never show up.

**`use_models`** (§2.6) narrows a request to named YANG modules, taken from the `ModelData` list the
target returned in `Capabilities`. If the client gives a list, the target "MUST NOT utilize data
tree elements that are defined in schema modules outside the specified set". If it gives none, the
target uses every module it supports. A multi-vendor controller uses this to say "answer only from
the models I was built against", so a router with newer or extra modules can't surprise it.

</details>

```mermaid
sequenceDiagram
  participant C as collector
  participant R as router (gNMI)
  C->>R: Subscribe (STREAM, on-change: oper-state)
  R->>C: Update: oper-state = up (initial sync)
  R->>C: sync_response = true
  Note over R: link flaps down for 2 s
  R->>C: Update: oper-state = down (t = T1)
  Note over R: link recovers
  R->>C: Update: oper-state = up (t = T2)
```

### Why `sync_response` and router timestamps matter

Two small fields in every `SubscribeResponse` prevent subtle monitoring bugs:

- **`sync_response`**: marks the boundary between the initial snapshot of existing state and live updates. Say a collector alerts on `"oper-state: down"` *before* `sync_response` arrives. Every time it restarts, it pages engineers for every port that was shut down on purpose.
- **`timestamp`**: nanoseconds since 1970, a 64-bit number. The **router** stamps it when it samples the value, not when the packet reaches the collector. So throughput computed from router timestamps (`delta octets / delta time`) stays accurate even if the management network delays a telemetry packet by 200 milliseconds.

```show
title: The snapshot, then sync_response, then live events
text: "An on-change subscription to every interface's oper-state on r1. 56 of r1's ports have no cable, so they are down before anything happens."
simplifies: "The snapshot's 60 interfaces are cut to five lines; the JSON is cut to path and value."
scene: {type: terminal, host: "collector", prompt: "#", from: "auto-telemetry (throwaway run), gnmic 0.49.0 against SR Linux r1"}
simulate:
  - caption: "First the snapshot: every current value, 4 up and 56 down. Those downs are old news, not events."
    run:
      cmd: "gnmic ... subscribe --path '/interface[name=*]/oper-state' --stream-mode on-change"
      out: |
        "time": "2026-12-19T19:09:25.658181958Z",
          "Path": "interface[name=ethernet-1/1]/oper-state",  "interface/oper-state": "up"
        "time": "2026-12-19T19:09:25.659041291Z",
          "Path": "interface[name=ethernet-1/2]/oper-state",  "interface/oper-state": "up"
          "Path": "interface[name=ethernet-1/3]/oper-state",  "interface/oper-state": "down"
          "Path": "interface[name=ethernet-1/4]/oper-state",  "interface/oper-state": "down"
          ... 54 more down, then mgmt0 and system0 up
      hl: {"\"down\"": muted}
  - caption: "sync_response, \"snapshot done\", marks the end of the snapshot. A collector that alerted before this line would page for 56 ports that were already down."
    run:
      out: |
        {
          "sync-response": true
        }
      hl: {"\"sync-response\": true": info}
  - caption: "Now ethernet-1/2 really goes down (admin disable). The update carries r1's own timestamp."
    run:
      out: |
        "time": "2026-12-19T19:09:28.648237585Z",
          "Path": "interface[name=ethernet-1/2]/oper-state",  "interface/oper-state": "down"
      hl: {"\"down\"": bad}
  - caption: "2.1 seconds later it is back up, and r1 says so."
    run:
      out: |
        "time": "2026-12-19T19:09:30.783745003Z",
          "Path": "interface[name=ethernet-1/2]/oper-state",  "interface/oper-state": "up"
      hl: {"\"up\"": ok}
```

<details class="deeper"><summary>Going deeper: wildcards in paths, and why answers never contain them</summary>

The subscription above asked for `/interface[name=*]/oper-state` and got back 60 answers, each with a
real name. That is a wildcard at work. The OpenConfig path conventions define two kinds:

- **`*`, one level.** A `PathElem` whose name is `*` matches any single node at that level. A
  wildcard can also stand in for a **key value**, as `name=*` does here: "every entry of the
  `interface` list".
- **`...`, any depth.** A `PathElem` named `...` selects all matching descendants, however deep. The
  conventions compare it to `//` in XPath, the query language for Extensible Markup Language (XML)
  documents.

Where may you use them? The conventions say wildcards are used "particularly for telemetry
subscriptions or `Get` requests", and the specification (§3.3.1) says a `Get` path "MAY utilize
wildcards". For a `Set`, the only wildcard rule the specification gives is for `delete`: a delete
path with wildcards "MUST be expanded by the target". Think twice before writing one. A wildcard
delete removes everything it matches, in one atomic transaction.

**Answers are always concrete.** The conventions say wildcards "should not appear in paths returned
by a device in telemetry notifications". The snapshot above shows the effect: you asked once with
`*`, and every update names its own interface, `interface[name=ethernet-1/1]`,
`interface[name=ethernet-1/2]`, and so on. That is what lets `gnmic` turn the key into a label
(`tags.interface_name` in `auto-telemetry`): there is always a real name to copy.

Three more details save debugging time:

- **Keys are strings.** Key values are carried "as string values, regardless of their type within
  the schema". A numeric key such as `subinterface[index=0]` travels as the text `"0"`.
- **The root is an empty list.** The path `/` is a `Path` with zero elements. That is "not the same
  as a path consisting of a single empty string element".
- **A wide wildcard is a big request.** `/interface[name=*]` with no leaf after it asks for every
  leaf of every interface. On a large router, an `ON_CHANGE` snapshot of that is a lot of data
  before `sync_response` arrives. Name the leaves you need.

</details>

### Cadence versus load

Every sampled update costs something three times: Central Processing Unit (CPU) cycles on the router to encode it, bandwidth on the management Local Area Network (LAN), and storage writes on the collector. Consider a fabric of 400 leaf switches, each with 64 ports (25,600 interfaces in all):

| Sample interval | Interface counter snapshots per second (fleet-wide) |
|---|---|
| `1 s` | 25,600 snapshots / s |
| `10 s` | 2,560 snapshots / s |
| `30 s` | 853 snapshots / s |

Sampling every port at 1 second makes ten times the load of 10 seconds. Good telemetry design mixes modes. Put state on `ON_CHANGE`: no traffic while healthy, and an alert at once on failure. Tune `SAMPLE` intervals per path: faster for critical uplink drop counters, slower for low-priority optical sensors.

<details class="deeper"><summary>Going deeper: gNMI versus NETCONF and RESTCONF, and dial-in versus dial-out</summary>

Three model-driven protocols share the same YANG schemas:
- **Network Configuration Protocol (NETCONF)** (RFC 6241): runs over SSH (TCP port 830) with Extensible Markup Language (XML) encoding; includes explicit candidate locking and standardized `confirmed-commit`.
- **RESTCONF** (RFC 8040): maps YANG paths onto HTTP or HTTP Secure (HTTPS) verbs (`GET`, `PUT`, `PATCH`, `DELETE`) with JSON or XML.
- **gNMI**: runs over gRPC and HTTP/2 with binary Protocol Buffers and `JSON_IETF`, unifying configuration and high-speed streaming telemetry in one protocol.

Standard gNMI `Subscribe` is **dial-in**: the collector opens the TCP and TLS connection to each router's gRPC port, so router configurations don't need collector addresses. Some vendors also offer **dial-out** gRPC telemetry, where routers open connections out to a collector. That helps when routers sit behind firewalls or Network Address Translation (NAT).

</details>

<details class="deeper"><summary>Going deeper: gNMI's siblings, gNOI and gRIBI</summary>

gNMI handles one kind of job: reading and writing values in a YANG tree. Much of running a network
doesn't fit that shape. "Reboot now", "ping this address" or "install this software image" aren't
values you could `Set` or `Get`. OpenConfig answers with more gRPC services that run on the same
kind of connection, with the same TLS and the same Protocol Buffers.

- **gRPC Network Operations Interface (gNOI)**: in its repository's words, "a set of gRPC-based
  microservices for executing operational commands on network devices". Its `System` service alone
  defines `Ping`, `Traceroute`, `Time`, `SetPackage`, `SwitchControlProcessor`, `Reboot`,
  `RebootStatus`, `CancelReboot` and `KillProcess`. Other parts of the repository cover areas such
  as certificates (`cert`), files (`file`), the operating system (`os`), health (`healthz`) and
  factory reset.
- **gRPC Routing Information Base Interface (gRIBI)**: an interface "via which entries can be
  injected from an external client to a network element". Here a program installs routing entries
  directly. It doesn't write configuration that a routing protocol then acts on.

The gRPC call shapes from earlier show up here too. gNOI's `Ping` and `Traceroute` are **server
streaming**: one request, then a stream of replies as the results come in. That is the
same reason `Subscribe` is a stream. The answer arrives over time, so the reply is a stream rather
than one message at the end.

For a learner, the lesson is that "gNMI" means configuration and telemetry. Operational actions
live in separate services with their own specifications, so check which of them your router
implements before you plan an automation that needs more than gNMI.

</details>

```quiz
question: "Why should a collector ignore down states that arrive before sync_response?"
choices:
  - text: "They are the snapshot of existing state, not new events"
    correct: true
    why: "Alerting on them would page for ports that were already down, every time the collector restarts."
  - text: "They are always stale and wrong"
    why: "They're accurate current values; they just aren't changes."
  - text: "The router sends random values before sync"
    why: "The snapshot is real state."
```

```quiz
question: "Why compute throughput from the router's timestamps rather than arrival times?"
choices:
  - text: "The router stamps when it sampled; management-network delays would distort arrival times"
    correct: true
    why: "Delta octets over the router's delta time stays accurate even if packets are delayed."
  - text: "Collectors have no clock"
    why: "They do, but their clock measures arrival, not sampling."
  - text: "Arrival times are in seconds, router timestamps in bytes"
    why: "Both are times; the router's is the right one for the sample."
```

## What goes wrong and how you see it

- **Using `update` when you needed `replace`.** Stale IP addresses or old Access Control List (ACL) entries stay on the router, because `update` only merges. A `Get --type config` shows the extra entries still there.
- **Replacing too high in the tree.** A `replace` on `/interface[name=lo0]` with only an IPv4 address deletes the interface's description and resets the leaves you left out to their defaults.
- **Asking for a `config false` path with `--type config`.** SR Linux returns a gRPC `InvalidArgument` error, because state leaves don't exist in the `running` configuration.
- **Silent dead `on-change` streams.** A firewall or Network Address Translation (NAT) gateway can drop a quiet TCP connection while the network is healthy. Production collectors turn on gRPC keepalives or the gNMI `heartbeat_interval`, so a quiet router still proves the stream is alive.
- **A flapping optic flooding `on-change` subscribers.** A bad transceiver bouncing fifty times a second floods every subscribed collector, unless interface hold-timers (`hold-time up/down`) or suppression intervals damp the flap.


```show
title: "Five gNMI mistakes, and the signal for each"
text: "The list above: what goes wrong and what tells you so."
simplifies: "One line per mistake; the Set and Subscribe sections explain each mechanism."
scene: {type: table}
tables:
  mistakes:
    columns: [mistake, you see, the fix]
    rows:
      - [update instead of replace, old entries still there, replace the subtree]
      - [replace too high, "description, leaves reset", replace only what you own]
      - [config false with CONFIG, InvalidArgument, "--type state"]
      - [quiet stream dropped, no updates and no error, keepalive or heartbeat]
      - [flapping optic, a flood of on-change, hold timers]
simulate:
  - caption: "update merges, so stale addresses stay; replace too high wipes the leaves you left out. A Get --type config shows both."
    mark: {mistakes: {update instead of replace: warn, replace too high: bad}}
  - caption: "Reading a config false leaf as CONFIG fails with InvalidArgument, as in auto-gnmi."
    mark: {mistakes: {config false with CONFIG: info}}
  - caption: "An on-change stream that goes quiet looks the same as a healthy network. Keepalives or heartbeat_interval make a dead stream noticeable."
    mark: {mistakes: {quiet stream dropped: warn}}
  - caption: "The opposite: an optic flapping fifty times a second floods every subscriber, unless hold timers damp it."
    mark: {mistakes: {flapping optic: warn}}
```

```quiz
question: "An on-change stream has been silent for an hour while the network is healthy. How does the collector know it's still alive?"
choices:
  - text: "gRPC keepalives or a gNMI heartbeat_interval prove the stream is up even with no changes"
    correct: true
    why: "A NAT or firewall may have dropped a quiet connection without anyone noticing."
  - text: "Silence proves everything is fine"
    why: "Silence also looks like a dead stream; you need a heartbeat to tell them apart."
  - text: "The router resends the snapshot every minute"
    why: "Snapshots come only at subscription start, unless you use heartbeats or sampling."
```

<details class="deeper"><summary>Going deeper: keepalives, pings and flow control on a stream that never ends</summary>

A `STREAM` subscription can stay open for weeks. Two HTTP/2 mechanisms decide whether that works:
ping frames, which prove the connection is alive, and flow control, which decides what happens
when the collector falls behind.

**Ping frames.** HTTP/2 has a frame type, `PING`, just for checking the other end (RFC 9113 §6.7). A ping
carries 8 octets of opaque data. The receiver must send the same 8 octets back with the ACK flag
set. The RFC gives two uses: measuring a minimal round-trip time, and checking whether an idle
connection still works.

**gRPC keepalive** sends those pings on a timer. The gRPC keepalive guide names the settings:

- `KEEPALIVE_TIME`, the gap between pings. On a client it is off by default.
- `KEEPALIVE_TIMEOUT`: if no ACK comes back within it, the sender closes the connection. The
  default is 20 seconds.
- `KEEPALIVE_WITHOUT_CALLS`: whether to ping even with no call open. It is off by default.

The guide's reason for keepalive fits telemetry exactly: long-lived connections "might be
considered as idle by proxy or load balancers". A quiet `ON_CHANGE` stream is precisely such a
connection.

**Don't ping too fast.** Servers protect themselves. A gRPC server by default accepts pings no more
often than every 5 minutes (`PERMIT_KEEPALIVE_TIME`) unless data is flowing. A client that pings
faster gets a `GOAWAY` frame, with `too_many_pings` as its debug data. The `GOAWAY` frame (RFC 9113 §6.8) starts
the shutdown of the whole connection, so every subscription on it ends. The guide advises not to
set keepalive "much below one minute". Match the client's keepalive to what the router's server
allows.

**Keepalive versus `heartbeat_interval`.** They prove different things. A ping that comes back
proves that the TCP, TLS and HTTP/2 layers are alive end to end. A gNMI heartbeat resends the
subscribed values themselves, so it also proves the router is still producing telemetry for this
subscription. Many collectors use both.

**Flow control: what happens when the collector falls behind.** HTTP/2 lets each receiver advertise
how many octets it is prepared to receive, on each stream and on the connection as a whole (RFC 9113
§5.2). The starting window is 65,535 octets. As the receiver reads data, it opens the window again
with WINDOW_UPDATE frames.

Suppose a collector stops reading, for example because its database is slow. It stops opening the
window, and once the window is used up the router may not send more DATA on that stream. What the
router then does with the updates it can't send, such as holding them, dropping them or closing the
stream, is up to its implementation. HTTP/2 only stops it from sending.

One detail makes the two mechanisms work together: "only DATA frames are subject to flow control".
Pings are not DATA, so keepalive still works on a stream whose window is full. A stalled collector
and a dead connection look different, if you watch both.

</details>

```quiz
question: "A collector's keepalive pings are answered, but no updates arrive on its on-change stream. What has it proven?"
choices:
  - text: "Only that the connection works end to end; a heartbeat_interval would also prove the router is still producing values"
    correct: true
    why: "A ping tests TCP, TLS and HTTP/2. A heartbeat resends the subscribed values themselves."
  - text: "That the subscription is healthy and nothing changed"
    why: "The connection is alive, but pings say nothing about the router's telemetry for this subscription."
  - text: "That the router has crashed"
    why: "A crashed router wouldn't answer the pings."
```

```quiz
question: "A controller's Set ends with DEADLINE_EXCEEDED. What may it assume about the router?"
choices:
  - text: "Nothing yet: the change may or may not have been committed, so it retries the same replace or reads the path back"
    correct: true
    why: "gRPC says DEADLINE_EXCEEDED may come even when a state-changing operation succeeded, and cancellation doesn't roll back."
  - text: "The change was rolled back, because the call failed"
    why: "Cancellation and deadlines don't undo work that the router already did."
  - text: "The change was applied, because the router got the request"
    why: "It may have failed validation or never been processed. Only a Get or a retry settles it."
```

## Summary

- SSH gives a program a person's terminal, with prompts and banners mixed into the output. gNMI
  replaces it with typed binary messages for both configuration and telemetry on one encrypted
  connection.
- A gNMI message is a Protocol Buffers message with a five-byte gRPC prefix, carried in HTTP/2
  inside TLS over TCP.
- Capabilities tells a client which models and encodings a router supports. Get reads a snapshot,
  and its data type chooses between configuration, state or both.
- The JSON encoding of RFC 7951 writes 64-bit counters as strings and lists as arrays, and adds a
  module name wherever a path crosses into another module.
- A Set applies deletes, then replaces, then updates, as one transaction. If any part fails, all of
  it is rolled back.
- An update leaves stale entries alone, and a replace removes them. Because a replace states the
  whole subtree, a controller that lost the reply can send it again.
- A stream subscription samples counters on a timer and sends states on change. The router's own
  timestamps keep computed rates accurate.
- A collector must wait for the end of the first snapshot before it treats updates as changes, and
  it needs keepalives or heartbeats to tell a quiet stream from a dead one.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| gNMI | An OpenConfig service over gRPC for configuration and streaming telemetry | Why a dedicated transport beats SSH |
| Protocol Buffers | The compact binary format that defines the exact gNMI messages | The gNMI protocol stack |
| Target | The router that answers gNMI requests | Capabilities and Get |
| Capabilities | The call that returns the gNMI version, the models and the encodings | Capabilities and Get |
| Get data type | Chooses configuration, state, operational values or everything | Capabilities and Get |
| Replace | Makes a subtree match the payload exactly, deleting what was not sent | Worked example: update versus replace |
| Idempotent | Sending the same request again leaves the same end state | Idempotence: safe retries on an unreliable network |
| Sample | Push the current value every interval, changed or not | SubscriptionList modes and Stream modes |
| On change | Push a snapshot, then a new value only when it changes | SubscriptionList modes and Stream modes |
| Sync response | The message that ends the first snapshot; later updates are live | Why sync_response and router timestamps matter |
| Cadence | How often samples are sent, traded against load on router, network and collector | Cadence versus load |
| Heartbeat | Resends a value even when nothing changed, to show the stream is alive | What goes wrong and how you see it |

## Check your understanding

1. A single gNMI `SetRequest` includes an `update` for a prefix list, a `delete` for a static route, and a `replace` for an interface container. In what order does the target execute them, and what happens if the final `update` fails YANG validation?

   <details class="deeper"><summary>Answer</summary>

   The target always executes `delete`, then `replace`, then `update` (gNMI spec §3.4 and §3.4.3). If the `update` fails validation, the entire `SetRequest` is rolled back atomically — neither the `delete` nor the `replace` takes effect.

   </details>

2. Why does `JSON_IETF` (RFC 7951) encode a 64-bit interface packet counter like `in-packets` as `"14"` (a JSON string) instead of `14` (a JSON number)?

   <details class="deeper"><summary>Answer</summary>

   Standard JSON parsers in languages like JavaScript store numbers as 64-bit Institute of Electrical and Electronics Engineers (IEEE) 754 floating-point values. Those lose integer precision above 2^53. Quoting 64-bit integers as strings means no counter is silently rounded.

   </details>

3. A collector restarts and opens an `on-change` subscription to every interface's `oper-state` across 200 routers. Why must it wait for `sync_response` before firing "link just went down" alerts?

   <details class="deeper"><summary>Answer</summary>

   Before `sync_response`, the router is sending the initial snapshot of every interface's current state — including ports that have been intentionally shut down for months. Only updates arriving *after* `sync_response` represent live transitions.

   </details>

4. You want to detect a 2-second link flap immediately *and* track interface throughput without flooding the collector. Which gNMI stream mode fits each requirement?

   <details class="deeper"><summary>Answer</summary>

   Use `ON_CHANGE` for `oper-state` so both the down and up transitions arrive immediately with zero idle traffic, and `SAMPLE` at a chosen interval (for example, 2–10 s) for the `statistics` counter container — or `TARGET_DEFINED` to let the router pick both automatically.

   </details>

## Where you'll see this

- `auto-gnmi`: enabling SR Linux's gRPC/gNMI server, running `Capabilities` and `Get` (`CONFIG` vs `STATE`), removing a stale address with `replace` vs `update`, and verifying multi-path atomic `Set` idempotence.
- `auto-telemetry`: running `SAMPLE`, `ON_CHANGE`, and `TARGET_DEFINED` subscriptions with `gnmic`, catching a 2-second link flap, and building a declarative YAML Ain't Markup Language (YAML) collector pipeline.
- `auto-config-as-code`: using `Get --type config` for drift detection, `Set --replace-file` for declarative reconciliation, and `Get --type state` for post-change operational validation.

## Reference

- A. Shaikh and J. George, ["SDN in the Management Plane: OpenConfig and Streaming Telemetry"](https://research.google/pubs/sdn-in-the-management-plane-openconfig-and-streaming-telemetry/), NANOG 64, San Francisco 2015: vendor-specific CLIs and step-by-step configuration, publish/subscribe telemetry with devices streaming structured data (why a dedicated transport; Introduction).
- R. Shakir, A. Shaikh, P. Borman, M. Hines, C. Lebsack, C. Morrow (Google), ["gRPC Network Management Interface"](https://datatracker.ietf.org/meeting/98/materials/slides-98-rtgwg-gnmi-intro-draft-openconfig-rtgwg-gnmi-spec-00.pdf), IETF 98 RTGWG slides 2017, and [draft-openconfig-rtgwg-gnmi-spec-00](https://datatracker.ietf.org/doc/draft-openconfig-rtgwg-gnmi-spec/00/), March 2017: one service for configuration and telemetry; streaming benefits over SNMP: data on a frequency or on state change, as soon as available, no single large request, only changed items (why a dedicated transport; Introduction).
- C. Lebsack and R. Shakir, ["SNMP is dead"](https://research.google/pubs/pub47773/), NANOG 73, 2018: networks beyond what SNMP and CLI scraping can monitor; streaming telemetry in production at Google across vendors (why a dedicated transport; Introduction).
- [Ylönen, "SSH - Secure Login Connections over the Internet"](https://www.usenix.org/legacy/publications/library/proceedings/sec96/full_papers/ylonen/ylonen.ps): SSH first published July 1995; intended as a replacement for rsh, rlogin, rcp, rdist and telnet (why a dedicated transport).
- [About gRPC](https://grpc.io/about/), "The story behind gRPC": Stubby, used for over a decade; March 2015 decision to build its next version as open source (Going deeper: where gRPC and Protocol Buffers came from).
- [Protocol Buffers, History](https://protobuf.dev/history/): Proto1 developed from early 2001, "a bit of a mess"; Proto2 a complete rewrite keeping most of the design (Going deeper: where gRPC and Protocol Buffers came from).
- L. Lhotka, [RFC 7951 §1](https://www.rfc-editor.org/rfc/rfc7951.html#section-1), August 2016: YANG 1.1 defines only XML encoding; the aim of defining JSON rules (How JSON_IETF encodes YANG trees).
- [gRPC over HTTP/2 protocol](https://github.com/grpc/grpc/blob/master/doc/PROTOCOL-HTTP2.md): request path `/Service/Method`, `content-type: application/grpc`, Length-Prefixed-Message (1-byte compressed flag, 4-byte big-endian length); DATA frames need not align with messages.
- [RFC 9113](https://www.rfc-editor.org/rfc/rfc9113.html): HTTP/2. §4.1 (every frame starts with a 9-octet header); §5 (streams multiplexed on one connection); §5.2 (flow control per stream and per connection, WINDOW_UPDATE, 65,535-octet initial window, only DATA frames flow-controlled); §6.7 (`PING`: 8 octets of opaque data, echoed with ACK; round-trip time and idle-connection check); §6.8 (`GOAWAY` starts connection shutdown) (Going deeper: keepalives).
- [RFC 7951 §4, §5.4, §6.1](https://www.rfc-editor.org/rfc/rfc7951.html): `JSON_IETF`: module-qualified names, lists as arrays, 64-bit numbers as strings.
- [RFC 8446 §5.1](https://www.rfc-editor.org/rfc/rfc8446.html#section-5.1): the TLS record header: content type, legacy version, 16-bit length.
- [OpenConfig gNMI Specification](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md): §2.1 and §2.2.1 (timestamps), §2.2.2 (`PathElem`), §2.2.2.1 (`target`), §2.7 (`origin`), §3.1 (TLS required, no fallback to unencrypted sessions), §3.3.1 (Get data types), §3.4, §3.4.1, §3.4.3, §3.4.4, §3.4.6 (Set contents, order, transactions, replace of a list, `union_replace`, deletes of missing paths), §3.5.1.2 and §3.5.1.5 (Subscribe modes); §2.3 (encodings: JSON the minimum, JSON with no further constraints, BYTES opaque, PROTO as `TypedValue`, ASCII format agreed out of band, JSON and JSON_IETF not mixed), §3.3.1 (`Unimplemented` for an unsupported encoding; Get paths may use wildcards), §3.4.6 (wildcard deletes expanded by the target), §2.6 and §3.5.1.2 (`use_models`, `updates_only`), §3.5.1.5.1 (`ONCE` ends with `sync_response` and closes), §3.5.1.5.3 (`POLL`: each poll generates updates for all paths); §3.5.1.5.2 (STREAM subscriptions: `sample_interval` in nanoseconds, `InvalidArgument` for unsupported intervals, 0 for the fastest rate, `suppress_redundant` per leaf, `heartbeat_interval`, `TARGET_DEFINED`).
- [gnmi.proto](https://github.com/openconfig/gnmi/blob/master/proto/gnmi/gnmi.proto): package `gnmi`, service `gNMI` with Capabilities, Get, Set and the bidirectional Subscribe; `GetRequest.DataType` (`ALL = 0`, `CONFIG`, `STATE`, `OPERATIONAL`), `Encoding` (`JSON = 0` to `JSON_IETF = 4`), `TypedValue`; zero values `STREAM` and `TARGET_DEFINED`; deprecated `Path.element` (1) replaced by `elem` (3); reserved field 3 and names `alias` (`Notification`) and `use_aliases` (`SubscriptionList`); `float_val` and `decimal_val` deprecated for `double_val` (14) (Going deeper: Protocol Buffers, encodings).
- [gNMI authentication](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-authentication.md): username and password carried in the RPC metadata over the encrypted connection; authorization against the device's authentication, authorization and accounting (AAA) system.
- [gRPC status codes](https://github.com/grpc/grpc/blob/master/doc/statuscodes.md): `DEADLINE_EXCEEDED` (4), which for state-changing operations may be returned even if the operation completed; `INVALID_ARGUMENT` (3), `NOT_FOUND` (5), `PERMISSION_DENIED` (7), `UNIMPLEMENTED` (12), `UNAVAILABLE` (14), `UNAUTHENTICATED` (16).
- [IANA Service Name and Transport Protocol Port Number Registry](https://www.iana.org/assignments/service-names-port-numbers): TCP 9339 `gnmi-gnoi`.
- [Protocol Buffers encoding guide](https://protobuf.dev/programming-guides/encoding/): tag `(field_number << 3) | wire_type`; wire types `VARINT`, `I64`, `LEN`, `I32`; 150 as `96 01`; old parsers skip unknown fields; fields in any order; last value wins for repeated scalars, embedded messages merged (Going deeper: Protocol Buffers).
- [Protocol Buffers language guide (proto3)](https://protobuf.dev/programming-guides/proto3/): reserve deleted field numbers and names, because reuse makes decoding ambiguous; zero defaults; no way to tell an implicit field set to its default from one left out; first enumeration value must be 0 (Going deeper: Protocol Buffers).
- [gRPC core concepts](https://grpc.io/docs/what-is-grpc/core-concepts/): unary, server streaming, client streaming and bidirectional streaming calls; independent streams with order kept in each; deadlines and `DEADLINE_EXCEEDED`; cancellation by either side, with changes made before it not rolled back (Going deeper: four kinds of gRPC call).
- [gRPC keepalive guide](https://grpc.io/docs/guides/keepalive/): keepalive sends HTTP/2 PING frames; `KEEPALIVE_TIME` off by default on clients, `KEEPALIVE_TIMEOUT` 20 seconds, `KEEPALIVE_WITHOUT_CALLS` off; server `PERMIT_KEEPALIVE_TIME` 5 minutes; `GOAWAY` with `too_many_pings`; avoid keepalive much below one minute; idle connections and proxies (Going deeper: keepalives).
- [gNMI path conventions](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-path-conventions.md): single-level `*` and multi-level `...` wildcards, wildcards as key values, used for subscriptions and Get, never returned by a device; keys carried as strings; the root path as a zero-length list (Going deeper: wildcards).
- [gNOI repository](https://github.com/openconfig/gnoi) and [gnoi system.proto](https://github.com/openconfig/gnoi/blob/main/system/system.proto): gRPC microservices for operational commands; the `System` service's nine RPCs, with `Ping` and `Traceroute` server streaming (Going deeper: gNOI and gRIBI).
- [gRIBI repository](https://github.com/openconfig/gribi): gRPC Routing Information Base Interface, for injecting entries from an external client into a network element (Going deeper: gNOI and gRIBI).
- `auto-gnmi` and `auto-telemetry` in this module: `r1`'s `system grpc-server default` configuration, the `mgmt` server containerlab enables, and the encodings SR Linux 25.10 advertises (Going deeper: the gNMI server on SR Linux, encodings).
