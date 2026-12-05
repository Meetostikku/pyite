# gNMI protocol, encodings, and streaming telemetry

A Yet Another Next Generation (YANG) data model gives a router a clean internal tree, but programs running on another server still need a reliable, encrypted way to read, write, and watch that tree over the network. This lesson explains the **gRPC Network Management Interface (gNMI)** from the wire up: its transport stack, its four Remote Procedure Calls (RPCs), how JavaScript Object Notation (JSON) values are encoded, why `Set` is atomic and idempotent, and how streaming telemetry replaces five-minute polling.

## Why a dedicated transport beats SSH

Running scripts over Secure Shell (SSH) was designed for a human sitting at a keyboard. Each command opens a shell session or feeds lines into a pseudo-terminal, mixes prompt strings and banners with output, and forces the client to poll repeatedly to discover changes.

gNMI, defined by the OpenConfig working group, replaces terminal sessions with a typed binary RPC protocol built specifically for model-driven networking. Both configuration management and high-frequency telemetry share one encrypted connection over Internet Protocol (IP) and Hypertext Transfer Protocol (HTTP) version 2.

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

- **Transmission Control Protocol (TCP) and Transport Layer Security (TLS)**: carry the session reliably (commonly on TCP port `57400` on SR Linux and many OpenConfig targets) and encrypt both credentials and payloads. In production, the client verifies the router's X.509 certificate against a trusted Certificate Authority (CA) so an attacker on the management network cannot intercept passwords; skipping verification is safe only in isolated labs, and disabling TLS altogether sends credentials in cleartext.
- **Hypertext Transfer Protocol (HTTP) version 2**: multiplexes many independent request/response exchanges and long-lived telemetry streams over a single TCP/TLS connection, eliminating repeated handshakes and head-of-line blocking between requests.
- **gRPC and Protocol Buffers**: define the exact binary message structures (`GetRequest`, `SetRequest`, `SubscribeResponse`) so clients in Go, Python, or Rust talk to any compliant router with zero text parsing.
- **gNMI**: maps four network management RPCs onto that gRPC service (OpenConfig gNMI specification §3).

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
- **`ALL`**: returns both configuration and operational state merged, matching the Network Management Datastore Architecture (NMDA) `operational` (`state`) view.

### How `JSON_IETF` encodes YANG trees (RFC 7951)

The most common human-readable gNMI encoding is **`JSON_IETF`**, defined in Request for Comments (RFC) 7951 (*JSON Encoding of Data Modeled with YANG*). Three rules from RFC 7951 explain details that often surprise first-timers reading gNMI output:

1. **64-bit integers are JSON strings** (RFC 7951 §6.1). Standard JavaScript numbers lose precision above 2^53, so YANG `int64` and `uint64` counters — such as `in-packets: "14"` and `in-octets: "1362"` — are encoded as quoted strings rather than bare numbers.
2. **YANG lists are JSON arrays** (RFC 7951 §5.4). Even if an interface has only one IPv4 address, `address` is encoded as `[{"ip-prefix": "10.255.10.1/32"}]`, never as a bare object.
3. **Module prefixes disambiguate namespaces** (RFC 7951 §4). When a path or payload crosses YANG modules, top-level names carry a `module-name:` prefix (such as `srl_nokia-interfaces:interface`), while child nodes in the same module omit the prefix.

## Atomic Set: delete, replace, update, and idempotence

A single gNMI **`SetRequest`** can contain three lists of operations: `delete`, `replace`, and `update` (gNMI spec §3.4.2). No matter what order the client lists them, the target **must** execute them in one deterministic sequence inside a single atomic transaction:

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

## Streaming telemetry: why polling misses events

Traditional monitoring relies on **polling**: every five minutes, a server queries each router via the Simple Network Management Protocol (SNMP) or Command-Line Interface (CLI) scripts. Think of checking a patient's heart rate once every five minutes: you miss every brief arrhythmia in between, and any ten-second spike gets averaged flat across three hundred seconds.

**Streaming telemetry** (gNMI **`Subscribe`**, spec §3.5) inverts the relationship. The collector opens one persistent HTTP/2 stream and tells the router which YANG paths it cares about; the router **pushes** updates directly from its operational state tree as events happen or timers fire.

### SubscriptionList modes and Stream modes

A `SubscribeRequest` sets two levels of mode (gNMI spec §3.5.1.5):

1. **List mode** (for the whole subscription):
   - **`ONCE`**: stream one complete snapshot of every requested path, send `sync_response`, and close the stream. Useful for large state dumps without `Get` size limits.
   - **`POLL`**: keep the stream open and send a fresh snapshot only when the collector sends an explicit `Poll` message.
   - **`STREAM`**: keep the stream open indefinitely and push updates continuously.
2. **Stream mode** (per path inside a `STREAM` subscription):
   - **`SAMPLE`**: push the current value every `sample_interval` (for example, every 2 s or 10 s), whether it changed or not. Built for **counters** (`in-packets`, `in-octets`, `out-discarded-packets`) that change on every packet.
   - **`ON_CHANGE`**: push an initial snapshot, send `sync_response`, and then stay completely silent until the leaf's value changes — pushing the new value within milliseconds. Built for **state** (`oper-state`, Border Gateway Protocol (BGP) `session-state`).
   - **`TARGET_DEFINED`**: let the router pick the right mode per leaf — `ON_CHANGE` for state leaves and `SAMPLE` for counters.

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

## What goes wrong and how you see it

- **Using `update` when you needed `replace`.** Stale IP addresses or old Access Control List (ACL) entries remain on the router indefinitely because `update` only merges. A `Get --type config` reveals the extra entries still present.
- **Replacing too high in the tree.** Sending a `replace` on `/interface[name=lo0]` with only an IPv4 address deletes the interface's description and resets omitted leaves to their defaults.
- **Querying a `config false` path with `--type config`.** The router returns a gRPC `InvalidArgument` error because operational leaves do not exist in the `running` configuration datastore.
- **Silent dead `on-change` streams.** An idle firewall or NAT gateway can drop a quiet TCP connection while the network is healthy. Production collectors enable gRPC keepalives or gNMI `heartbeat_interval` so a silent router still proves the stream is alive.
- **Flapping optic flooding `on-change` subscribers.** A bad transceiver bouncing fifty times a second floods every subscribed collector unless interface hold-timers (`hold-time up/down`) or suppression intervals damp the flap.

## Check your understanding

1. A single gNMI `SetRequest` includes an `update` for a prefix list, a `delete` for a static route, and a `replace` for an interface container. In what order does the target execute them, and what happens if the final `update` fails YANG validation?

   <details class="deeper"><summary>Answer</summary>

   The target always executes `delete`, then `replace`, then `update` (gNMI spec §3.4.2). If the `update` fails validation, the entire `SetRequest` is rolled back atomically — neither the `delete` nor the `replace` takes effect.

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
