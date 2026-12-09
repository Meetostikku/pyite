# gNMI protocol, encodings, and streaming telemetry

A Yet Another Next Generation (YANG) data model gives a router a clean internal tree, but programs running on another server still need a reliable, encrypted way to read, write, and watch that tree over the network. This lesson explains the **gRPC Network Management Interface (gNMI)** from the wire up: its transport stack, its four Remote Procedure Calls (RPCs), how JavaScript Object Notation (JSON) values are encoded, why `Set` is atomic and idempotent, and how streaming telemetry replaces five-minute polling.

## Why a dedicated transport beats SSH

Running scripts over Secure Shell (SSH) was designed for a human sitting at a keyboard. Each command opens a shell session or feeds lines into a pseudo-terminal, mixes prompt strings and banners with output, and forces the client to poll repeatedly to discover changes.

gNMI, defined by the OpenConfig working group, replaces terminal sessions with a typed binary RPC protocol built specifically for model-driven networking. Both configuration management and high-frequency telemetry share one encrypted connection over Internet Protocol (IP) and Hypertext Transfer Protocol (HTTP) version 2.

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

- **Transmission Control Protocol (TCP) and Transport Layer Security (TLS)**: carry the session reliably (on TCP port `57400` by default on SR Linux; the Internet Assigned Numbers Authority (IANA) registered port `9339` for gNMI, and vendors differ) and encrypt both credentials and payloads. In production, the client verifies the router's X.509 certificate against a trusted Certificate Authority (CA) so an attacker on the management network cannot intercept passwords; skipping verification is safe only in isolated labs, and disabling TLS altogether sends credentials in cleartext.
- **Hypertext Transfer Protocol (HTTP) version 2**: multiplexes many independent request/response exchanges and long-lived telemetry streams over a single TCP/TLS connection, so there is one handshake instead of one per request, and a slow reply on one stream doesn't hold up the others at the HTTP level. (A lost TCP segment still delays every stream until it is retransmitted, because they share one TCP connection.)
- **gRPC and Protocol Buffers**: define the exact binary message structures (`GetRequest`, `SetRequest`, `SubscribeResponse`) so clients in Go, Python, or Rust talk to any compliant router with zero text parsing.
- **gNMI**: maps four network management RPCs onto that gRPC service (OpenConfig gNMI specification §3).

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

<details class="deeper"><summary>Going deeper: authentication, authorization and what TLS protects</summary>

The gNMI specification (§3.1) requires TLS and forbids falling back to an unencrypted session;
implementations still offer an insecure mode for labs. Two separate questions are answered per call:

- **Who is the client?** Either by its X.509 certificate (mutual TLS, where the router checks the
  client's certificate as the client checks the router's) or by a username and password sent in the
  gRPC **metadata** (HTTP/2 headers) of every RPC. Without TLS those headers cross the network in
  clear text, which is why `--insecure` belongs only in a lab.
- **What may it do?** The router authorizes each RPC against the user's role, so a telemetry
  account can Subscribe but not Set. The gNMI authentication guidance has the device check the
  username against its usual authorization system (often Terminal Access Controller Access-Control System Plus, TACACS+).

`--skip-verify` in a client keeps encryption but trusts any certificate, which defeats protection
against a man in the middle on the management network. In production, the router's certificate
is issued by a Certificate Authority (CA) the collector trusts.

</details>

```show
title: Many gNMI calls share one TLS connection
text: A collector opens one connection to r1 on TCP port 57400 and runs several RPCs over it.
simplifies: One router; HTTP/2 framing is drawn as separate frames.
stage:
  nodes:
    coll: {at: [150, 200], kind: host, label: collector}
    r1: {at: [750, 200], kind: router}
  links: [coll-r1]
simulate:
  - caption: TCP and a TLS handshake, once. In production the collector checks r1's certificate against a trusted CA.
    send: [{from: coll, to: r1, label: TLS ClientHello, color: "#1c7ed6"}, {from: r1, to: coll, label: certificate, color: "#1c7ed6", at: 0.4}]
  - caption: HTTP/2 carries a long-lived Subscribe stream and a Get on the same connection at once. Neither waits for the other.
    send:
      - {from: coll, to: r1, label: "stream 1: Subscribe", color: "#2b8a3e"}
      - {from: coll, to: r1, label: "stream 3: Get", color: "#e8590c", at: 0.2}
  - caption: Replies come back interleaved, each in its own stream, as binary Protocol Buffers messages.
    send:
      - {from: r1, to: coll, label: "stream 3: GetResponse", color: "#c2255c"}
      - {from: r1, to: coll, label: "stream 1: update", color: "#2b8a3e", at: 0.2}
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

### Capabilities and Get

A controller managing mixed routers starts with **`Capabilities`**. The target replies with its gNMI protocol version (for example, `0.10.0`), the list of `ModelData` entries (each YANG module's name, organization, and revision date), and its supported value encodings (such as `JSON_IETF`, `PROTO`, and `ASCII`).

Once the client knows what schemas and encodings the router speaks, **`Get`** reads one or more paths from a chosen data type:

- **`CONFIG`**: returns only `config true` leaves from the running configuration. Requesting a `config false` leaf directly (such as `oper-state`) under `CONFIG` fails with an `InvalidArgument` error; requesting a parent container omits all `config false` children.
- **`STATE`**: returns read-only `config false` operational leaves (link state, counters, learned neighbors).
- **`OPERATIONAL`**: only the read-only leaves the schema marks as operational; `gnmi.proto` describes them as values that relate to processes or interactions running on the device (counters, neighbor tables), as opposed to read-only leaves that only echo configuration. Few tools use it.
- **`ALL`** (the default when the request names no type): returns both configuration and operational state merged, matching the Network Management Datastore Architecture (NMDA) `operational` (`state`) view.

<details class="deeper"><summary>Going deeper: what a Get really looks like on the wire</summary>

gNMI messages are Protocol Buffers, so they have no text form on the wire, but tools print them in
"prototext". A Get for the loopback's IPv4 configuration, as the client builds it:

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

The most common human-readable gNMI encoding is **`JSON_IETF`**, defined in Request for Comments (RFC) 7951 (*JSON Encoding of Data Modeled with YANG*). Three rules from RFC 7951 explain details that often surprise first-timers reading gNMI output:

1. **64-bit integers are JSON strings** (RFC 7951 §6.1). Standard JavaScript numbers lose precision above 2^53, so YANG `int64` and `uint64` counters — such as `in-packets: "14"` and `in-octets: "1362"` — are encoded as quoted strings rather than bare numbers.
2. **YANG lists are JSON arrays** (RFC 7951 §5.4). Even if an interface has only one IPv4 address, `address` is encoded as `[{"ip-prefix": "10.255.10.1/32"}]`, never as a bare object.
3. **Module prefixes disambiguate namespaces** (RFC 7951 §4). When a path or payload crosses YANG modules, top-level names carry a `module-name:` prefix (such as `srl_nokia-interfaces:interface`), while child nodes in the same module omit the prefix.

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

A single gNMI **`SetRequest`** can contain three lists of operations: `delete`, `replace`, and `update` (gNMI spec §3.4.1). No matter what order the client lists them, the target **must** execute them in one deterministic sequence inside a single atomic transaction (gNMI specification §3.4 and §3.4.3):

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

Suppose loopback `lo0.0` currently holds two Internet Protocol (IP) version 4 (IPv4) addresses: `10.255.10.1/32` (intended) and `10.255.99.1/32` (left behind by a manual test). Your controller sends a `SetRequest` carrying only `10.255.10.1/32` under `/interface[name=lo0]/subinterface[index=0]/ipv4`:

- As an **`update`**: gNMI merges your payload into the existing tree. `10.255.10.1/32` is already present, and `10.255.99.1/32` is untouched — the stale address survives.
- As a **`replace`**: gNMI makes the target subtree match your payload **exactly**. Any child not present in your JSON — including `10.255.99.1/32` — is deleted in the same transaction.

The trade-off with `replace` is **scope**. Replacing `/interface[name=lo0]/subinterface[index=0]/ipv4` removes stale IPv4 addresses safely, while leaving the interface's description alone; replacing `/interface[name=lo0]` without including `description` or `admin-state` wipes them out too.

### Idempotence: safe retries on an unreliable network

What if a controller sends a `SetRequest`, the router commits it, and the reply is lost to a brief network blip? The controller does not know whether the change landed.

Because YANG paths are keyed and `replace` declares the complete desired subtree, gNMI `Set` is naturally **idempotent**: sending the exact same `SetRequest` once, twice, or ten times produces the exact same router state with no duplicate entries and no interface flap. The controller can simply retry safely.

<details class="deeper"><summary>Going deeper: union_replace, list replace rules and what "idempotent" doesn't promise</summary>

**Replacing a list.** The specification (§3.4.4) says that when a replace names a node that is a
collection (a YANG list), every entry not in the payload is removed; an update to a list only adds
or changes entries. That is the rule your stale `10.255.99.1/32` falls under.

**union_replace.** A newer operation (specification §3.4.1 and §3.4.4) lets a client send a full
configuration that mixes Command-Line Interface (CLI) text and model data, which the target merges and then applies as one
replace. A request that uses it may contain no delete, replace or update. It exists because few
devices model every feature, so "replace the whole config" otherwise needs both forms.

**What idempotence doesn't cover.** Sending the same replace twice leaves the same configuration,
but it isn't free. Each Set is still a commit: the router validates it and records it. Whether a
target skips nodes whose value didn't change, or re-applies them, is implementation behaviour that
the specification doesn't fix. Measure your platform before building a controller that resends its
whole intent every minute. An `update` that appends to a
leaf-list, or a `delete` of something already gone (the specification, §3.4.6, says such a delete is silently accepted), are idempotent too; a
request that creates a list entry with a generated key is not.

</details>

```show
title: A lost reply, a safe retry
text: A controller's Set lands on r1, but the reply is lost.
simplifies: One router and one path, /interface[name=lo0]/subinterface[index=0]/ipv4.
stage:
  nodes:
    ctrl: {at: [150, 200], kind: host, label: controller}
    r1: {at: [750, 200], kind: router}
  links: [ctrl-r1]
tables:
  "r1: lo0.0 ipv4":
    columns: [address]
    rows:
      - [10.255.10.1/32]
      - [10.255.99.1/32]
simulate:
  - caption: The controller sends a replace with only 10.255.10.1/32. r1 commits it atomically and the stale address goes.
    send:
      - from: ctrl
        to: r1
        label: SetRequest
        color: "#e8590c"
        pdu: {proto: gNMI SetRequest, replace: ".../subinterface[index=0]/ipv4", Value: "[10.255.10.1/32]"}
    tables: {"r1: lo0.0 ipv4": {del: [10.255.99.1/32]}}
  - caption: The SetResponse is lost in a network blip. The controller can't tell whether the change landed.
    send: [{from: r1, to: ctrl, label: SetResponse, color: "#c2255c", drop: "lost on the management network"}]
  - caption: It sends the same request again. The keyed path and replace give the same result, so r1 answers OK and nothing changes or flaps.
    send: [{from: ctrl, to: r1, label: SetRequest (retry), color: "#e8590c"}, {from: r1, to: ctrl, label: OK, color: "#c2255c", at: 0.5}]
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

Traditional monitoring relies on **polling**: every five minutes, a server queries each router via the Simple Network Management Protocol (SNMP) or Command-Line Interface (CLI) scripts. Think of checking a patient's heart rate once every five minutes: you miss every brief arrhythmia in between, and any ten-second spike gets averaged flat across three hundred seconds.

**Streaming telemetry** (gNMI **`Subscribe`**, spec §3.5) inverts the relationship. The collector opens one persistent HTTP/2 stream and tells the router which YANG paths it cares about; the router **pushes** updates directly from its operational state tree as events happen or timers fire.

### SubscriptionList modes and Stream modes

A `SubscribeRequest` sets two levels of mode (gNMI spec §3.5.1.2 and §3.5.1.5):

1. **List mode** (for the whole subscription):
   - **`ONCE`**: stream one complete snapshot of every requested path, send `sync_response`, and close the stream. Useful for large state dumps without `Get` size limits.
   - **`POLL`**: keep the stream open and send a fresh snapshot only when the collector sends an explicit `Poll` message.
   - **`STREAM`**: keep the stream open indefinitely and push updates continuously.
2. **Stream mode** (per path inside a `STREAM` subscription):
   - **`SAMPLE`**: push the current value every `sample_interval` (for example, every 2 s or 10 s), whether it changed or not. Built for **counters** (`in-packets`, `in-octets`, `out-discarded-packets`) that change on every packet.
   - **`ON_CHANGE`**: push an initial snapshot, send `sync_response`, and then stay completely silent until the leaf's value changes, pushing the new value as soon as the router notices it. Built for **state** (`oper-state`, Border Gateway Protocol (BGP) `session-state`).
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

- **`sync_response`**: marks the exact boundary between the initial snapshot of existing state and live event updates. A collector that alerts on `"oper-state: down"` *before* receiving `sync_response` will page engineers for every intentionally shutdown port the moment the collector restarts.
- **`timestamp`**: a 64-bit nanosecond epoch stamped by the **router** when it sampled the value, not when the packet reached the collector. Computing link throughput (`delta octets / delta time`) from router timestamps remains accurate even if the management network delays a telemetry packet by 200 milliseconds.

```show
title: The snapshot, then sync_response, then live events
text: A collector restarts and subscribes on change to oper-state on r1, which has one port shut down on purpose.
simplifies: Two ports only; heartbeats not shown.
stage:
  nodes:
    coll: {at: [150, 200], kind: host, label: collector}
    r1: {at: [750, 200], kind: router}
  links: [coll-r1]
simulate:
  - caption: The router first sends every current value, the snapshot. ethernet-1/9 is down because it was shut on purpose. That isn't a new event.
    send:
      - {from: r1, to: coll, label: "e1/1 up", color: "#2b8a3e"}
      - {from: r1, to: coll, label: "e1/9 down", color: "#c2255c", at: 0.2}
  - caption: sync_response marks the end of the snapshot. A collector that alerted before this would page for every port that was already down.
    send: [{from: r1, to: coll, label: sync_response, color: "#1c7ed6"}]
  - caption: Now ethernet-1/1 really fails. The update carries the router's own nanosecond timestamp from when it sampled the value, so delays on the way don't skew the timing.
    send:
      - from: r1
        to: coll
        label: e1/1 down
        color: "#c92a2a"
        pdu: {proto: SubscribeResponse, Path: "interface[e1/1]/oper-state", Value: down, Timestamp: router clock (ns)}
```

### Cadence versus load

Every sampled update costs Central Processing Unit (CPU) cycles on the router to serialize, bandwidth on the management Local Area Network (LAN), and storage writes on the collector. Consider a fabric of 400 leaf switches, each with 64 ports (25,600 interfaces total):

| Sample interval | Interface counter snapshots per second (fleet-wide) |
|---|---|
| `1 s` | 25,600 snapshots / s |
| `10 s` | 2,560 snapshots / s |
| `30 s` | 853 snapshots / s |

Sampling every port at 1 second generates ten times the load of 10 seconds. Good telemetry design mixes modes: put operational state on `ON_CHANGE` (zero traffic when healthy, immediate alerts on failure) and tune `SAMPLE` intervals per path — faster for critical uplink drop counters, slower for low-priority optical sensors.

<details class="deeper"><summary>Going deeper: gNMI versus NETCONF and RESTCONF, and dial-in versus dial-out</summary>

Three model-driven protocols share the same YANG schemas:
- **Network Configuration Protocol (NETCONF)** (RFC 6241): runs over SSH (TCP port 830) with Extensible Markup Language (XML) encoding; includes explicit candidate locking and standardized `confirmed-commit`.
- **RESTCONF** (RFC 8040): maps YANG paths onto Hypertext Transfer Protocol (HTTP) or HTTP Secure (HTTPS) verbs (`GET`, `PUT`, `PATCH`, `DELETE`) with JSON or XML.
- **gNMI**: runs over gRPC and HTTP/2 with binary Protocol Buffers and `JSON_IETF`, unifying configuration and high-speed streaming telemetry in one protocol.

Standard gNMI `Subscribe` is **dial-in**: the collector initiates the TCP/TLS connection to each router's gRPC port, keeping router configs free of collector addresses. Some vendors also offer **dial-out** gRPC telemetry, where routers initiate outbound connections to a collector — useful when routers sit behind firewalls or Network Address Translation (NAT).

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

- **Using `update` when you needed `replace`.** Stale IP addresses or old Access Control List (ACL) entries remain on the router indefinitely because `update` only merges. A `Get --type config` reveals the extra entries still present.
- **Replacing too high in the tree.** Sending a `replace` on `/interface[name=lo0]` with only an IPv4 address deletes the interface's description and resets omitted leaves to their defaults.
- **Querying a `config false` path with `--type config`.** The router returns a gRPC `InvalidArgument` error because operational leaves do not exist in the `running` configuration datastore.
- **Silent dead `on-change` streams.** An idle firewall or NAT gateway can drop a quiet TCP connection while the network is healthy. Production collectors enable gRPC keepalives or gNMI `heartbeat_interval` so a silent router still proves the stream is alive.
- **Flapping optic flooding `on-change` subscribers.** A bad transceiver bouncing fifty times a second floods every subscribed collector unless interface hold-timers (`hold-time up/down`) or suppression intervals damp the flap.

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

## Seen in a running lab

`auto-gnmi` and `auto-telemetry` run these RPCs from a Linux host against SR Linux router `r1` at
`192.168.1.1:57400`, with the `gnmic` client.

**Capabilities.** The version, encodings and models `r1` announces:

```text
ctrl# gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify capabilities
gNMI version: 0.10.0
supported models:
  - urn:ietf:params:xml:ns:yang:ietf-netconf-monitoring:ietf-netconf-monitoring, IETF NETCONF (Network Configuration) Working Group, 2010-10-04
  - urn:ietf:params:xml:ns:yang:ietf-yang-library:ietf-yang-library, IETF NETCONF (Network Configuration) Working Group, 2019-01-04
  - urn:nokia.com:srlinux:aaa:aaa:srl_nokia-aaa, Nokia, 2025-10-31
  - urn:nokia.com:srlinux:aaa:aaa-password:srl_nokia-aaa-password, Nokia, 2025-07-31
  - urn:nokia.com:srlinux:aaa:aaa-types:srl_nokia-aaa-types, Nokia, 2023-03-31
  - urn:nokia.com:srlinux:acl:acl:srl_nokia-acl, Nokia, 2025-10-31
...
supported encodings:
  - JSON_IETF
  - PROTO
  - ASCII
  - 52
  - 42
  - 43
  - 45
  - 44
  - 46
  - 47
  - 48
  - 49
  - 50
  - 53
```

The first line is the gNMI specification version the target implements. Each model line gives the
module's namespace and name, its organization and its revision date; `r1` listed 294 of them, almost
all `srl_nokia-*`. Of the encodings, `JSON_IETF`, `PROTO` and `ASCII` are names from the gNMI
specification's `Encoding` enum. The numbers are values outside that enum, which `gnmic` can only
print as numbers: Nokia's own encodings. Plain `JSON` and `BYTES` are absent, so a client asking for
them would be refused.

**The wrong data type.** The same `oper-state` path read as `CONFIG` and as `STATE`: the first
returns `InvalidArgument`, the second the value:

```text
ctrl# gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify get --encoding json_ietf --type config --path "/interface[name=ethernet-1/2]/oper-state"
target "192.168.1.1:57400" Get request failed: "192.168.1.1:57400" GetRequest failed: rpc error: code = InvalidArgument desc = Path not valid - unknown element 'oper-state'. Options are [breakout-mode, transceiver, ethernet, subinterface, sflow, lag, name, description, admin-state, mtu, loopback-mode, vlan-tagging, tpid]
Error: one or more requests failed

ctrl# gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify get --encoding json_ietf --type state --path "/interface[name=ethernet-1/2]/oper-state"
[
  {
    "source": "192.168.1.1:57400",
    "timestamp": 1796793281170818190,
    "time": "2026-12-09T05:14:41.17081819Z",
    "updates": [
      {
        "Path": "srl_nokia-interfaces:interface[name=ethernet-1/2]/oper-state",
        "values": {
          "srl_nokia-interfaces:interface/oper-state": "up"
        }
      }
    ]
  }
]
```

With `--type config`, `r1` looks the path up among configuration leaves only, and `oper-state` is
`config false`, so the gRPC status is `InvalidArgument`. The error lists the elements that do exist
in the configuration tree at that point. With `--type state`, the same path returns its value. The
`timestamp` is nanoseconds since 1970 (`gnmic` adds the readable `time`), and the path comes back
module-qualified, `srl_nokia-interfaces:interface`, as JSON_IETF requires.

**A subscription's first seconds.** Sampled counters every 3 s and the target-defined `oper-state`,
with the initial snapshot and the `sync_response` marker visible in the event output:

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
as seconds, the nanosecond timestamps are `...366.868`, `...369.868` and `...372.869`. Every sample carries all 18 counters under `statistics` (trimmed here to three), whether
they changed or not, which is the cost of `sample` mode: between the second and third samples only
`in-packets` (and `in-octets` and `in-discarded-packets`) moved. No line in this output marks the
`sync_response`; the first event of each subscription is its initial snapshot, which that marker
would close.

## Check your understanding

1. A single gNMI `SetRequest` includes an `update` for a prefix list, a `delete` for a static route, and a `replace` for an interface container. In what order does the target execute them, and what happens if the final `update` fails YANG validation?

   <details class="deeper"><summary>Answer</summary>

   The target always executes `delete`, then `replace`, then `update` (gNMI spec §3.4 and §3.4.3). If the `update` fails validation, the entire `SetRequest` is rolled back atomically — neither the `delete` nor the `replace` takes effect.

   </details>

2. Why does `JSON_IETF` (RFC 7951) encode a 64-bit interface packet counter like `in-packets` as `"14"` (a JSON string) instead of `14` (a JSON number)?

   <details class="deeper"><summary>Answer</summary>

   Standard JSON parsers in languages like JavaScript represent numbers as 64-bit Institute of Electrical and Electronics Engineers (IEEE) 754 floating-point values, which lose integer precision above 2^53. Quoting 64-bit integers as strings guarantees no counter bits are silently rounded.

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

- [OpenConfig gNMI Specification §3.5.1.5.2](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md): STREAM subscriptions: sample_interval in nanoseconds, InvalidArgument for unsupported intervals, 0 for the fastest rate, suppress_redundant per leaf, heartbeat_interval, TARGET_DEFINED.
- [gRPC over HTTP/2 protocol](https://github.com/grpc/grpc/blob/master/doc/PROTOCOL-HTTP2.md): request path `/Service/Method`, `content-type: application/grpc`, Length-Prefixed-Message (1-byte compressed flag, 4-byte big-endian length); DATA frames need not align with messages.
- [gnmi.proto](https://github.com/openconfig/gnmi/blob/master/proto/gnmi/gnmi.proto): package `gnmi`, service `gNMI` with Capabilities, Get, Set and the bidirectional Subscribe.
- [RFC 9113 §4.1](https://www.rfc-editor.org/rfc/rfc9113#section-4.1): every HTTP/2 frame starts with a 9-octet header.
- [RFC 8446 §5.1](https://www.rfc-editor.org/rfc/rfc8446#section-5.1): the TLS record header: content type, legacy version, 16-bit length.
- [OpenConfig gNMI Specification](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md): §2.1 and §2.2.1 (timestamps), §2.2.2 (`PathElem`), §2.2.2.1 (`target`), §2.7 (`origin`), §3.1 (TLS required, no fallback to unencrypted sessions), §3.3.1 (Get data types), §3.4, §3.4.1, §3.4.3, §3.4.4, §3.4.6 (Set contents, order, transactions, replace of a list, `union_replace`, deletes of missing paths), §3.5.1.2 and §3.5.1.5 (Subscribe modes).
- [gnmi.proto](https://github.com/openconfig/gnmi/blob/master/proto/gnmi/gnmi.proto): `GetRequest.DataType` (`ALL = 0`, `CONFIG`, `STATE`, `OPERATIONAL`), `Encoding`, `TypedValue`.
- [gNMI authentication](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-authentication.md): username and password carried in the RPC metadata over the encrypted connection; authorization against the device's AAA.
- [gRPC status codes](https://github.com/grpc/grpc/blob/master/doc/statuscodes.md): `INVALID_ARGUMENT` (3), `NOT_FOUND` (5), `PERMISSION_DENIED` (7), `UNIMPLEMENTED` (12), `UNAVAILABLE` (14), `UNAUTHENTICATED` (16).
- [IANA Service Name and Transport Protocol Port Number Registry](https://www.iana.org/assignments/service-names-port-numbers): TCP 9339 `gnmi-gnoi`.
- [RFC 9113 §5](https://www.rfc-editor.org/rfc/rfc9113#section-5): HTTP/2 streams multiplexed on one connection.
