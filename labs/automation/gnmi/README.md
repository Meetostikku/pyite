# gNMI get and set

## Before you start

- `auto-yang`: Yet Another Next Generation (YANG) trees, paths, `running` versus `state` datastores, and atomic transactions.
- `auto-reading-gnmi-telemetry`: deeper dive into the gNMI protocol stack, `JSON_IETF` encoding rules, `SetRequest` execution order, and idempotence.
- `auto-primer`: overview of gNMI operations (`Capabilities`, `Get`, `Set`, `Subscribe`).

## Scenario

An automation controller, `ctrl`, sits on the management Local Area Network (LAN) (`192.168.1.0/24`) with Nokia SR Linux router `r1`. `r1` peers with `r2` over `10.0.1.0/31`. Both routers run SR Linux because it exposes its full YANG model over a built-in gRPC Network Management Interface (gNMI) server. FRRouting (FRR) does not ship a native gNMI server.

Right now, `r1` has gNMI listening only on its out-of-band management instance, not on `network-instance default` where `ctrl` sits. Also, `r1`'s loopback `lo0.0` carries a stale Internet Protocol (IP) version 4 (IPv4) address, `10.255.99.1/32`, next to its intended address `10.255.10.1/32`. A previous manual change left it behind.

In this lab you expose SR Linux's gNMI server to `ctrl`, which runs a command-line gNMI client called gnmic ([gnmic](https://gnmic.openconfig.net/)), and discover its schemas with `Capabilities`. You read configuration and state with `Get`. You use `replace` to wipe out the stale address that `update` leaves behind. Finally, you create a new loopback atomically and idempotently with a single `Set`.

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| `ctrl` | automation host (`gnmic`) | — | `eth1` `192.168.1.10/24` → `r1` |
| `r1` | gNMI target (SR Linux) | `system0` `10.255.0.1/32`; `lo0` `10.255.10.1/32`, `10.255.99.1/32` (stale); `lo1` `10.255.20.1/32` (Task 3) | `e1-1` `192.168.1.1/24` → `ctrl`; `e1-2` `10.0.1.0/31` → `r2` |
| `r2` | peer router (SR Linux) | `system0` `10.255.0.2/32` | `e1-1` `10.0.1.1/31` → `r1` |

## Concepts for this lab

### gNMI over gRPC: why not SSH and CLI?

In `auto-yang` you walked SR Linux's YANG tree by hand in the Command-Line Interface (CLI). A program could drive the same tree over Secure Shell (SSH), but it would still have to deal with terminal framing built for humans, mixed in with the structured data. gNMI gives programs a dedicated Application Programming Interface (API) instead. It is built on **gRPC**, a Remote Procedure Call (RPC) framework. From the top down, gRPC carries binary Protocol Buffers messages over Hypertext Transfer Protocol (HTTP) version 2. HTTP/2 is encrypted with Transport Layer Security (TLS) and runs over Transmission Control Protocol (TCP), commonly on port `57400`. For the full protocol walkthrough, see `auto-reading-gnmi-telemetry`.

```mermaid
block-beta
  columns 1
  A["gNMI RPCs (Capabilities · Get · Set · Subscribe)"]
  B["gRPC + Protocol Buffers framing"]
  C["HTTP/2 (multiplexed streams)"]
  D["TLS (encryption + certificates)"]
  E["TCP port 57400 / IP"]
```

HTTP/2 multiplexes many independent requests and streams over one long-lived TCP/TLS connection. So a controller can send `Get`, `Set` and streaming subscriptions without paying for a new handshake every time. TLS encrypts both credentials and payloads. In production, the client verifies the router's X.509 certificate against a Certificate Authority (CA). In this isolated lab, the client option `--skip-verify` accepts the self-signed certificate while keeping encryption on.

gNMI is not an Internet Engineering Task Force (IETF) Request for Comments (RFC). It is published by OpenConfig, an open source project led by an Operator Working Group of network operators, with contributions from equipment vendors and others ([OpenConfig](https://www.openconfig.net/)). Because the specification carries a version number, a client can learn which one a router implements from its Capabilities answer, as Part 1 shows.

### Capabilities, Get, and JSON_IETF encoding

gNMI defines four RPCs (OpenConfig gNMI specification §3):

- **`Capabilities`** (§3.2): asks the target what it supports: the gNMI version, the YANG modules (with organization and revision) and the value encodings. On SR Linux 25.10, `Capabilities` reports gNMI `0.10.0`, its loaded `srl_nokia-*` and Internet Engineering Task Force (IETF) modules, and the standard encodings `JSON_IETF`, `PROTO` and `ASCII` (plus vendor-specific encoding IDs).
- **`Get`** (§3.3): fetches one or more paths from a chosen view: `CONFIG` (running configuration only), `STATE` (read-only operational state) or `ALL` (both merged). The specification also defines `OPERATIONAL`, a subset of `STATE`, and makes `ALL` the default when no type is given.
- **`Set`** (§3.4): modifies configuration in a single atomic transaction.
- **`Subscribe`** (§3.5): streams telemetry updates (covered in `auto-telemetry`).

Values in `Get` and `Set` travel in a chosen **encoding**. **`JSON_IETF`** is JavaScript Object Notation (JSON) as Request for Comments (RFC) 7951 (*JSON Encoding of Data Modeled with YANG*) defines it: JSON whose keys match YANG names, with the rules `auto-yang` showed:

- keys carry a `module-name:` prefix when they cross namespaces;
- YANG lists become JSON arrays;
- 64-bit integer counters become JSON strings (RFC 7951 §6.1), so JavaScript parsers never lose precision.

On the wire, gNMI does not send a path as one text string. A `Path` is a structured Protocol Buffers message (OpenConfig gNMI specification §2.2.2). It is a list of `PathElem` entries, each holding a node `name` and an optional `key` map. For example, `/interface[name=lo0]/subinterface[index=0]/ipv4` travels as three elements: `interface` with key `name=lo0`, `subinterface` with key `index=0`, and `ipv4` with no keys. A request can also attach a shared `prefix`, so several paths under the same subtree don't repeat their common ancestors.

A `GetRequest` pairs one or more `Path` messages with a data `type` (`CONFIG`, `STATE` or `ALL`) and an `encoding` (`JSON_IETF`). The router replies with a `GetResponse` holding `Notification` messages. Each one is stamped with a 64-bit nanosecond `timestamp` from the router's own clock. Each carries an `Update` with the matched path and its typed value.

### Atomic Set: delete, replace, update, and idempotence

A single gNMI `SetRequest` can bundle any combination of three operations (gNMI spec §3.4 and §3.4.1):

1. **`delete`**: removes the listed paths first.
2. **`replace`**: overwrites the entire subtree at each path. Anything under that path that is missing from your payload is deleted.
3. **`update`**: merges your leaves into the existing tree, leaving sibling entries untouched.

Whatever order you list them in on the command line, the target **always** runs `delete`, then `replace`, then `update`. It commits all of them as one **atomic transaction**. If any operation breaks the YANG schema (such as a broken `leafref`), the target rejects the entire `SetRequest` and rolls back every change in it.

```mermaid
flowchart LR
  REQ["SetRequest<br/>(one RPC)"] --> D["1. delete"]
  D --> R["2. replace"]
  R --> U["3. update"]
  U --> V{"YANG<br/>valid?"}
  V -->|no| RB["Rollback all<br/>return error"]
  V -->|yes| OK["Commit atomically<br/>return SetResponse"]
```

**Idempotence** means that applying the same `SetRequest` once or ten times leaves the router in exactly the same state. `replace` declares the complete desired subtree, and `update` on keyed paths creates or overwrites entries by their key. So a controller can safely retry a timed-out `Set` without creating duplicates or flapping interfaces.

A small example shows the difference between `update` and `replace`. Picture a container whose list holds two entries, A and B, and a payload that lists only A. An `update` on the container merges A into the list, so B stays. A `replace` on the same container makes it match the payload exactly, so B is deleted. Part 2 runs both on `r1`'s loopback.

Behind the scenes, SR Linux runs every `SetRequest` inside its own private, exclusive candidate, named `gnmirpc-<n>`. So a Set fails if another session holds an exclusive candidate at that moment. Validation works as it does in the CLI. Suppose a multi-path `SetRequest` creates `/interface[name=lo1]` but binds a non-existent `/network-instance[name=default]/interface[name=lo9.0]`. The YANG `leafref` check fails, `r1` rolls back the entire RPC, and `lo1` is never created.

## Part 1 — Capabilities and Get over gRPC

### Discovering what a router speaks before touching it

A controller managing mixed hardware cannot guess which YANG modules or encodings a router supports. The `Capabilities` RPC answers that question. The client connects over TCP/TLS and sends an empty `CapabilityRequest`. It gets back the exact gNMI version, the supported encodings, and the list of YANG models with their revisions.

Once the client knows the target speaks `JSON_IETF`, `Get` reads any YANG path straight into structured JSON. There is no screen-scraping and no regular expression, and you choose explicitly between `--type config` and `--type state`.

```show
title: Capabilities and Get over gRPC (TCP 57400)
text: "Live: gNMI traffic on ctrl–r1 (TCP 57400) once Task 1 enables the gNMI server on r1."
live:
  link: ctrl:eth1
  filter: tcp port 57400
  label: "gNMI (TLS/HTTP/2)"
  color: "#1c7ed6"
simulate:
  - caption: "ctrl opens a TLS/HTTP/2 session to r1 on TCP port 57400 and sends a CapabilityRequest."
    send:
      - {from: ctrl, to: r1, label: "Capabilities", color: "#1c7ed6"}
    ports: {r1:e1-1: {text: "gNMI :57400", tone: info}}
  - caption: "r1 replies with gNMI 0.10.0, supported encodings (JSON_IETF, PROTO, ASCII), and its YANG models."
    send:
      - {from: r1, to: ctrl, label: "models + JSON_IETF", color: "#2b8a3e"}
  - caption: "ctrl sends GetRequest for /interface[name=ethernet-1/2]/oper-state; r1 returns structured JSON."
    send:
      - {from: ctrl, to: r1, label: "Get oper-state", color: "#e8590c"}
      - {from: r1, to: ctrl, label: "oper-state: up", color: "#c2255c", at: 0.7}
    ports: {r1:e1-1: {text: "gNMI active", tone: ok}}
```

```show
title: Capabilities, then Get, message by message
text: "What gnmic and r1 send for the two Task 1 commands. Each gnmic command opens its own TCP connection and TLS session."
simplifies: "The TLS records after the handshake are encrypted, so the RPC names come from the gnmic commands; TCP ACKs and the HTTP/2 SETTINGS frames are left out."
scene:
  type: ladder
  parties: [{ctrl: "ctrl · gnmic 0.49.0"}, {r1: "r1 · gNMI :57400"}]
  from: "auto-gnmi, gnmic 0.49.0 and tshark on ctrl:eth1, SR Linux r1"
simulate:
  - caption: "gnmic opens TCP to port 57400. Its first TLS hello (ClientHello) asks for HTTP/2 (ALPN h2) and offers encryption keys r1 doesn't accept (key shares), so r1 asks it to try again (HelloRetryRequest)."
    send:
      - {from: ctrl, to: r1, label: "SYN · TCP 57400"}
      - {from: r1, to: ctrl, label: "SYN, ACK", at: 0.3}
      - {from: ctrl, to: r1, label: "hello, asks for HTTP/2 (ClientHello)", at: 0.6}
      - {from: r1, to: ctrl, label: "try again, P-256 (HelloRetryRequest)", at: 0.9}
  - caption: "The second hello offers the key type r1 asked for (curve P-256). r1 answers TLS 1.3 with its clab-profile certificate; from here every record is encrypted."
    send:
      - {from: ctrl, to: r1, label: "hello again (ClientHello)"}
      - from: r1
        to: ctrl
        label: "TLS 1.3 + certificate (ServerHello)"
        at: 0.5
        pdu: {proto: TLS ServerHello, Version: TLS 1.3, Cipher suite: TLS_AES_128_GCM_SHA256, Key share: secp256r1}
  - caption: "The question 'what do you support?' (CapabilityRequest) is empty. The answer is the big one: about 39 kB from r1, listing 294 data models (YANG) and 14 encodings."
    send:
      - {from: ctrl, to: r1, label: "what do you support? (CapabilityRequest)"}
      - from: r1
        to: ctrl
        label: "models, encodings: 39 kB (Response)"
        at: 0.5
        pdu: {proto: gNMI CapabilityResponse, gNMI version: 0.10.0, Models: 294 (srl_nokia-*, ietf-*), Encodings: "JSON_IETF, PROTO, ASCII + 11 Nokia"}
        tag: [gNMI version, Models]
    mark: {ctrl: "capabilities printed"}
  - caption: "The second command is a new TCP connection and a new TLS handshake. Its read request (GetRequest) asks for one leaf of live status (type STATE)."
    send:
      - {from: ctrl, to: r1, label: "SYN + TLS handshake (new)"}
      - from: ctrl
        to: r1
        label: "read one status leaf (GetRequest)"
        at: 0.5
        pdu: {proto: gNMI GetRequest, Path: "/interface[name=ethernet-1/2]/oper-state", Type: STATE, Encoding: JSON_IETF}
  - caption: "r1 answers with the value and its own clock's nanosecond timestamp. Then gnmic closes the connection."
    send:
      - from: r1
        to: ctrl
        label: "GetResponse · oper-state up"
        pdu: {proto: gNMI GetResponse, Path: "interface[name=ethernet-1/2]/oper-state", Value: up, Timestamp: "1797703168558994515"}
        new: [Value]
      - {from: ctrl, to: r1, label: "FIN", at: 0.6}
    mark: {ctrl: "oper-state: up"}
```

**Predict:** If you run `gnmic get --type config` versus `--type state` on `/interface[name=ethernet-1/2]/oper-state`, what will each request return?

**Task 1.** On `r1`, enable a gRPC server named `default` bound to `network-instance default` on TCP port `57400`, serving `gnmi` with the container's `clab-profile` TLS profile.

```on:r1
enter candidate
set / system grpc-server default admin-state enable
set / system grpc-server default network-instance default
set / system grpc-server default port 57400
set / system grpc-server default services [ gnmi ]
set / system grpc-server default tls-profile clab-profile
commit now
```

```vendors
ios-xe:
  cmd: |
    configure terminal
    gnxi
    gnxi secure-trustpoint trustpoint1
    gnxi secure-server
    gnxi secure-port 57400
    end
    show gnxi state
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/prog/configuration/1712/b_1712_programmability_cg/m_1712_prog_gnmi.html
junos:
  cmd: |
    edit system services extension-service request-response grpc ssl
    set port 57400
    set local-certificate gnoi-server
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/grpc-network-services/topics/topic-map/grpc-services-configuring.html
sros:
  cmd: |
    configure private
    configure system { grpc admin-state enable }
    configure system { grpc gnmi admin-state enable }
    commit
    # this guide's example also sets allow-unsecure-connection (no TLS)
  doc: https://documentation.nokia.com/sr/23-10-1/books/peering-quick-reference/additional-system-configuration.html
```

Now query `r1` from `ctrl` with `gnmic`. (The `--skip-verify` flag accepts the lab's self-signed TLS certificate and still encrypts the session.) Or run **gNMI Capabilities on r1** and **gNMI Get r1 ethernet-1/2 state** from **Tests**:

```bash on:ctrl
gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify capabilities | head -25
gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify capabilities | grep -A 5 "supported encodings"
gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify get \
  --encoding json_ietf --type state \
  --path /interface[name=ethernet-1/2]/oper-state
```

```vendors
junos:
  cmd: show interfaces ge-0/0/1 terse
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-interfaces-terse.html
```

Sample output from `capabilities` and `get`:

```text
gNMI version: 0.10.0
supported models:
  - urn:ietf:params:xml:ns:yang:ietf-netconf-monitoring:ietf-netconf-monitoring, IETF NETCONF (Network Configuration) Working Group, 2010-10-04
  - urn:ietf:params:xml:ns:yang:ietf-yang-library:ietf-yang-library, IETF NETCONF (Network Configuration) Working Group, 2019-01-04
...
supported encodings:
  - JSON_IETF
  - PROTO
  - ASCII
  - 52
  - 42
```

```text
[
  {
    "source": "192.168.1.1:57400",
    "timestamp": 1796069457101037565,
    "time": "2026-11-30T20:10:57.101037565Z",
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

Every field in that `GetResponse` has a specific role:

| Field | Meaning |
|---|---|
| `source` | Target address (`192.168.1.1:57400`) that answered the RPC |
| `timestamp` / `time` | Nanosecond epoch and ISO-8601 time stamped by `r1`'s clock when the value was read |
| `updates[].Path` | Full YANG path including the `srl_nokia-interfaces:` module prefix (RFC 7951 §4) and list key `[name=ethernet-1/2]` |
| `updates[].values` | The typed value (`"up"`) decoded from the target's `state` datastore |

### What happened

`gnmic capabilities` returned three things:

- `gNMI version: 0.10.0`;
- the supported encodings: the standard `JSON_IETF`, `PROTO` and `ASCII`, plus Nokia vendor-specific encoding IDs `42`–`50`, `52` and `53`;
- SR Linux's loaded `srl_nokia-*` and IETF YANG models.

Notice that `/interface[name=ethernet-1/2]/oper-state` is the exact same YANG path you inspected in `auto-yang`.

With `--type state`, `r1` returned `"up"` with a nanosecond timestamp from the router's clock. Request that exact `config false` path with `--type config`, and SR Linux returns `rpc error: code = InvalidArgument desc = Path not valid - unknown element 'oper-state'`. `oper-state` does not exist in the `running` configuration datastore. (Querying the enclosing `/interface[name=ethernet-1/2]` container with `--type config` succeeds, and leaves out all `config false` leaves.)

In **Capture** on `ctrl–r1`, TCP port `57400` shows a TLS handshake followed by encrypted application data. Credentials and payloads never cross the wire in cleartext.

#### What `ctrl` printed

Captured in this lab, against `r1` at `192.168.1.1:57400`:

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

#### The wrong data type, as `ctrl` printed it

The same `oper-state` path read as `CONFIG` and as `STATE`: the first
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

<details class="deeper"><summary>Going deeper: what gnmic sends on TCP 57400, frame by frame</summary>

**Capture** on `ctrl–r1` shows only encrypted TLS records, but the layers inside them are always
the same, and knowing them explains most connection errors:

1. **TCP handshake** to `192.168.1.1:57400`. A `connection refused` here means no gRPC server is
   listening in that network instance, which was the state before Task 1.
2. **TLS handshake.** `r1` sends the certificate from its `clab-profile` TLS profile. Both sides
   agree on HTTP/2 through the TLS extension Application-Layer Protocol Negotiation (ALPN, value
   `h2`). A certificate error appears here when you leave out `--skip-verify`.
3. **HTTP/2 preface and SETTINGS.** The client sends a fixed 24-byte preface and both sides
   exchange SETTINGS frames (window sizes, maximum frame size). Nothing gNMI-specific yet.
4. **One stream per RPC.** A Get opens a new stream with a HEADERS frame carrying `:method POST`,
   `:path /gnmi.gNMI/Get`, `content-type: application/grpc`, and the gRPC **metadata**
   `username: admin` and `password: …`. That is why the password is protected only by TLS.
5. **DATA.** The GetRequest follows as one length-prefixed protobuf message: 1 byte compressed
   flag, 4 bytes length, then the message.
6. **Reply and trailers.** `r1` answers with HEADERS, a DATA frame holding the GetResponse, and a
   final HEADERS frame of **trailers** with `grpc-status` (0 for OK, 3 for `InvalidArgument`) and
   `grpc-message`, the text you saw for the `--type config` error.

A Subscribe is the same, except its stream stays open: the router keeps sending DATA frames on it
until either side ends the call.

</details>

<details class="deeper"><summary>Going deeper: the GetRequest in bytes</summary>

Inside the TLS records, the request is small and fully structured: no path string is ever parsed on
the router. Each gRPC message travels behind a 5-byte prefix (gRPC over HTTP/2, "Length-Prefixed-Message"):

```figure
type: header
title: gRPC message prefix in front of the GetRequest
note: "Layout from the gRPC over HTTP/2 protocol document; 55 bytes is the minimal GetRequest below."
fields:
  - {name: Compressed-Flag, short: C, bits: 8, value: 0, about: "1 only if the message is compressed"}
  - {name: Message-Length, bits: 32, value: 55, highlight: true, about: "unsigned, big-endian"}
  - {name: Message, bytes: var, value: "GetRequest (protobuf)"}
```

The message itself is Protocol Buffers. Every field starts with a **tag** byte, `(field number << 3) | wire type`;
wire type `2` (`LEN`) means "a length follows, then that many bytes" and is used for strings and nested
messages, and wire type `0` (`VARINT`) is a plain number (Protocol Buffers encoding guide). With the
field numbers from `gnmi.proto`, the smallest GetRequest for the path you queried, `type: STATE` and
`encoding: JSON_IETF`, is these 55 bytes:

```text
12 31                     path (field 2, LEN), 49 bytes follow
   1a 21                  elem (Path field 3, LEN), 33 bytes: one PathElem
      0a 09 "interface"   name (PathElem field 1)
      12 14               key (PathElem field 2, a map entry), 20 bytes
         0a 04 "name"            map key   (entry field 1)
         12 0c "ethernet-1/2"    map value (entry field 2)
   1a 0c                  elem, 12 bytes: the second PathElem
      0a 0a "oper-state"  name; no keys
18 02                     type (field 3, VARINT) = 2, STATE
28 04                     encoding (field 5, VARINT) = 4, JSON_IETF
```

Three things follow from this layout. A key is a map, so the router gets `name` and `ethernet-1/2` as
separate strings and never has to split `[name=ethernet-1/2]` itself. `CONFIG`, `STATE` and
`OPERATIONAL` are the numbers `1`, `2` and `3`, and `ALL` is `0`, which Protocol Buffers doesn't send
at all, so a request without a type asks for everything. And `JSON_IETF` is just the number `4`
(`JSON` is `0`, `PROTO` `2`, `ASCII` `3`), which is all `Capabilities` lists under supported encodings.
A real client may add fields such as a `prefix` or an `origin`; this is the minimum the specification needs.

</details>

> **Think about it:** Why does `gnmic` distinguish `--skip-verify` (TLS enabled, server certificate not checked against a CA) from `--insecure` (no TLS at all)? Which one leaks the router password on the wire?

```quiz
question: "gnmic get --type config on /interface[name=ethernet-1/2]/oper-state returns InvalidArgument. Why?"
choices:
  - text: "oper-state is config false, so it doesn't exist in the running configuration datastore"
    correct: true
    why: "Ask with --type state for operational leaves."
  - text: "gNMI isn't enabled on r1"
    why: "The same path works with --type state over the same server."
  - text: "The path needs a list key for oper-state"
    why: "oper-state is a leaf; the path is fine, the datastore is wrong."
```

```quiz
question: "What does gnmic capabilities tell a program before it sends any Get or Set?"
choices:
  - text: "The gNMI version, supported encodings, and which YANG models the router has loaded"
    correct: true
    why: "A program can choose paths and encodings that will work."
  - text: "The router's running configuration"
    why: "That's a Get; capabilities only describes what the server supports."
  - text: "The list of active subscriptions"
    why: "Capabilities is about models and encodings, not sessions."
```

## Part 2 — Atomic Set: update versus replace

### Why merging leaves stale configuration behind

Suppose `r1`'s loopback `lo0.0` is supposed to have only `10.255.10.1/32`, but an engineer added `10.255.99.1/32` during a test and forgot to remove it. Check `lo0.0` from `ctrl` right now:

```bash on:ctrl
gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify get \
  --encoding json_ietf --type config \
  --path /interface[name=lo0]/subinterface[index=0]/ipv4/address
```

You see both `10.255.10.1/32` and `10.255.99.1/32` inside the `address` JSON array. Suppose your automation sends a gNMI **`update`** containing `10.255.10.1/32`. gNMI merges it into the existing list, and `10.255.99.1/32` stays alive forever. A **`replace`** on the `ipv4` container declares the complete desired subtree instead, so `r1` atomically removes any address the payload doesn't list.

```show
title: Update merges stale state; replace enforces exact intent
text: "The same JSON payload sent twice to lo0.0's ipv4 container: once as an update, once as a replace."
simplifies: "$LO0_IPV4 stands for /interface[name=lo0]/subinterface[index=0]/ipv4; the JSON is cut to the lines that matter."
scene:
  - {type: terminal, host: "ctrl", prompt: "#", from: "auto-gnmi, gnmic 0.49.0 against SR Linux r1"}
  - type: table
tables:
  "r1 lo0.0":
    columns: [ip-prefix]
    rows: [["10.255.10.1/32"], ["10.255.99.1/32"]]
simulate:
  - caption: "Before the Set, r1's running configuration has two addresses on lo0.0. 10.255.99.1/32 is the stale one."
    run:
      cmd: "gnmic ... get --type config --path /interface[name=lo0]/subinterface[index=0]/ipv4/address"
      out: |
        "address": [
          { "ip-prefix": "10.255.10.1/32" },
          { "ip-prefix": "10.255.99.1/32" }
        ]
      hl: {"10.255.99.1/32": warn}
    mark: {"r1 lo0.0": {"10.255.99.1/32": warn}}
  - caption: "An update with only 10.255.10.1/32. r1 commits it and says UPDATE, but an update only adds and changes (a merge): nothing is removed."
    run:
      cmd: "gnmic ... set --update-path $LO0_IPV4 --update-value '{...10.255.10.1/32...}'"
      out: |
        "timestamp": 1797703177979918688,
        "results": [ { "operation": "UPDATE", "path": "interface[name=lo0]/subinterface[index=0]/ipv4" } ]
      hl: {UPDATE: info}
  - caption: "The Get right after still returns both addresses."
    run:
      cmd: "gnmic ... get --type config --path /interface[name=lo0]/subinterface[index=0]/ipv4/address"
      out: |
        "address": [
          { "ip-prefix": "10.255.10.1/32" },
          { "ip-prefix": "10.255.99.1/32" }
        ]
      hl: {"10.255.99.1/32": bad}
    mark: {"r1 lo0.0": {"10.255.99.1/32": bad}}
  - caption: "The same payload as a replace, an overwrite. r1 makes that branch of the tree (the container) exactly what was sent, so 10.255.99.1/32 goes."
    run:
      cmd: "gnmic ... set --replace-path $LO0_IPV4 --replace-value '{...10.255.10.1/32...}'"
      out: |
        "timestamp": 1797703178097709188,
        "results": [ { "operation": "REPLACE", "path": "interface[name=lo0]/subinterface[index=0]/ipv4" } ]
      hl: {REPLACE: ok}
    tables: {"r1 lo0.0": {del: ["10.255.99.1/32"]}}
  - caption: "The Get now returns one address: exactly the intent."
    run:
      cmd: "gnmic ... get --type config --path /interface[name=lo0]/subinterface[index=0]/ipv4/address"
      out: |
        "address": [
          { "ip-prefix": "10.255.10.1/32" }
        ]
      hl: {"10.255.10.1/32": ok}
    mark: {"r1 lo0.0": {"10.255.10.1/32": ok}}
```

### What if you send an update instead of a replace?

Run the `update` first and see for yourself that `10.255.99.1/32` does not disappear:

```bash on:ctrl
gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify -e json_ietf \
  set \
  --update-path /interface[name=lo0]/subinterface[index=0]/ipv4 \
  --update-value '{"admin-state":"enable","address":[{"ip-prefix":"10.255.10.1/32"}]}'

gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify get \
  --encoding json_ietf --type config \
  --path /interface[name=lo0]/subinterface[index=0]/ipv4/address
```

Notice the `SetResponse` prints `"operation": "UPDATE"` and `r1`'s commit timestamp, yet the follow-up `get` still returns both `10.255.10.1/32` and `10.255.99.1/32`.

**Predict:** The `update` printed `"operation": "UPDATE"`. Now you send the same JSON payload with `--replace-path`. What will the `SetResponse` name this time? And the payload never names `10.255.99.1/32`: how does `r1` know to delete it?

**Task 2.** From `ctrl`, use `gnmic set --replace-path` to replace `/interface[name=lo0]/subinterface[index=0]/ipv4` on `r1` with only `10.255.10.1/32` (and `admin-state: enable`), removing `10.255.99.1/32`.

```bash on:ctrl
gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify -e json_ietf \
  set \
  --replace-path /interface[name=lo0]/subinterface[index=0]/ipv4 \
  --replace-value '{"admin-state":"enable","address":[{"ip-prefix":"10.255.10.1/32"}]}'
```

Verify with `gnmic get` (or **gNMI Get r1 lo0 addresses** from **Tests**) and on `r1`:

```on:r1
info from running interface lo0 subinterface 0 ipv4 | as json
```

```vendors
junos:
  cmd: show interfaces lo0 terse
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-interfaces-terse.html
```

```text
{
  "admin-state": "enable",
  "address": [
    {
      "ip-prefix": "10.255.10.1/32"
    }
  ]
}
```

### What happened

The `update` merged `10.255.10.1/32` into the existing list and left `10.255.99.1/32` untouched. Switching to `--replace-path` told `r1` to make `/interface[name=lo0]/subinterface[index=0]/ipv4` match the payload **exactly**. So `r1` deleted `10.255.99.1/32` and kept `10.255.10.1/32`, in one atomic transaction. Nothing outside the `ipv4` container, such as `lo0`'s own `admin-state`, was touched.

<details class="deeper"><summary>Going deeper: what SR Linux does with a SetRequest, and what the SetResponse tells you</summary>

1. The gNMI server authenticates the RPC from the metadata and checks the user's role allows Set.
2. It opens a private, exclusive candidate for this RPC only.
3. It applies the operations in the specification's order: every `delete`, then every `replace`,
   then every `update`. For a replace on the `ipv4` container, the container is first emptied and
   then filled from your JSON; the specification (§3.4.4) says a replace of a list removes every
   entry not in the payload.
4. It commits the candidate through the same pipeline as `commit now` in the CLI: schema
   validation, then the applications' own checks, then apply. A failure anywhere rolls back the
   whole RPC.
5. It answers with a **SetResponse**: a timestamp and one `UpdateResult` per operation, each
   naming the path and the operation (`DELETE`, `REPLACE`, `UPDATE`) (specification §3.4.2). That is the
   `"operation": "UPDATE"` gnmic printed. On failure, the error comes in the gRPC status instead.

Because a gNMI Set goes through the normal commit, SR Linux records it the way it records CLI
commits (the commit records in its `system` state carry the user and the session type), so auditing
who changed what works the same way for people and programs.

</details>

This is why declarative automation prefers `replace` at the right scope: a subinterface's `ipv4` container, a peer group, a routing policy. The controller doesn't need to find out what an operator might have left behind before it enforces the desired state.

> **Think about it:** What happens if you run `--replace-path /interface[name=lo0]/subinterface[index=0]/ipv4` and forget to include `"admin-state":"enable"` in the JSON payload?

```quiz
question: "lo0.0 has 10.255.99.1/32 and 10.255.10.1/32. A replace on its ipv4 container sends only 10.255.10.1/32. What is left?"
choices:
  - text: "Only 10.255.10.1/32"
    correct: true
    why: "Replace makes the subtree exactly match the payload."
  - text: "Both addresses"
    why: "That's what update left."
  - text: "Nothing, because replace deletes first and fails"
    why: "The delete and add happen in one atomic transaction."
```

```quiz
question: "Why does declarative automation prefer replace at a well-chosen scope?"
choices:
  - text: "It enforces desired state without first finding out what stale data someone left behind"
    correct: true
    why: "The controller sends what should be there, and anything else under that path disappears."
  - text: "Replace is faster than update"
    why: "Speed isn't the reason; drift removal is."
  - text: "Replace at the root is always safe"
    why: "Too wide a scope would delete everything you didn't send; scope matters."
```

## Part 3 — Multi-path atomic Set and idempotence

### One transaction across multiple YANG branches

Real network changes rarely touch a single leaf. Creating a new loopback `lo1.0` and routing it means updating **two** branches of the YANG tree: `/interface[name=lo1]` and `/network-instance[name=default]/interface[name=lo1.0]`. If a script sent those as two separate requests and crashed in between, `lo1.0` would exist without being routed.

gNMI solves this by carrying several paths in a single `SetRequest`. Inside `r1`, the gNMI server opens its own private candidate and stages both paths. It validates every `leafref` (confirming `lo1.0` exists under `/interface[name=lo1]`) and commits them together.

Notice why `--update-value '{}'` works for `/network-instance[name=default]/interface[name=lo1.0]`. The list entry's only required leaf is its key, `name`. The path predicate `[name=lo1.0]` already supplies it, so an empty JSON object creates the binding cleanly.

Every path is also keyed (`[name=lo1]`, `[index=0]`, `[ip-prefix=10.255.20.1/32]`). So sending the exact same `SetRequest` again is **idempotent**: it succeeds and leaves `r1` in the identical state.

```show
title: One atomic Set creates and binds lo1.0 idempotently
text: "One SetRequest with two updates, then the very same request again."
simplifies: "The gnmic options and the JSON values are shortened to ...; the output is as printed, minus brackets."
scene: {type: terminal, host: "ctrl", prompt: "#", from: "auto-gnmi, gnmic 0.49.0 against SR Linux r1"}
simulate:
  - caption: "Before Task 3, r1 has no lo1: the Get comes back with a timestamp and no updates at all."
    run:
      cmd: "gnmic ... get --type config --path /interface[name=lo1]"
      out: |
        "source": "192.168.1.1:57400",
        "timestamp": 1797703178358924730,
        "time": "2026-12-19T17:59:38.35892473Z"
      hl: {"1797703178358924730": muted}
  - caption: "One Set, two paths. r1 commits both in one transaction: one timestamp, one result per path."
    run:
      cmd: "gnmic ... set --update-path /interface[name=lo1] ... --update-path ...interface[name=lo1.0] ..."
      out: |
        "timestamp": 1797703178408816855,
        "results": [
          { "operation": "UPDATE", "path": "interface[name=lo1]" },
          { "operation": "UPDATE", "path": "network-instance[name=default]/interface[name=lo1.0]" }
        ]
      hl: {"1797703178408816855": info, "interface[name=lo1]": ok, "network-instance[name=default]/interface[name=lo1.0]": ok}
  - caption: "The same command again. r1 answers the same way with a new timestamp; each path names one entry by its key (lo1, lo1.0), and those entries are already there, so nothing is added."
    run:
      cmd: "gnmic ... set --update-path /interface[name=lo1] ... --update-path ...interface[name=lo1.0] ..."
      out: |
        "timestamp": 1797703178477877564,
        "results": [
          { "operation": "UPDATE", "path": "interface[name=lo1]" },
          { "operation": "UPDATE", "path": "network-instance[name=default]/interface[name=lo1.0]" }
        ]
      hl: {"1797703178477877564": info}
```

**Predict:** This Set uses `update`, not `replace`. Suppose someone added a second address to `lo1.0` between your two runs. Would the second run remove it? Why or why not?

**Task 3.** From `ctrl`, send a single `gnmic set` that creates `lo1` (`admin-state: enable`, description `gnmi-managed`, `subinterface 0` with IPv4 `10.255.20.1/32`) and binds `lo1.0` to `network-instance default`. Then run the exact same command a second time to confirm idempotence.

```bash on:ctrl
gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify -e json_ietf \
  set \
  --update-path /interface[name=lo1] \
  --update-value '{"admin-state":"enable","description":"gnmi-managed","subinterface":[{"index":0,"ipv4":{"admin-state":"enable","address":[{"ip-prefix":"10.255.20.1/32"}]}}]}' \
  --update-path /network-instance[name=default]/interface[name=lo1.0] \
  --update-value '{}'
```

Run it a second time, then verify on `r1`:

```on:r1
info from state interface lo1 | as json
info from state network-instance default interface lo1.0 | as json
```

```vendors
junos:
  cmd: show interfaces lo0 terse
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-interfaces-terse.html
```

### What happened

Both `/interface[name=lo1]` and `/network-instance[name=default]/interface[name=lo1.0]` were applied in a single atomic transaction. `lo1.0` came up immediately in `network-instance default` (`oper-state: "up"`). Running the identical `gnmic set` a second time returned `OK` without creating duplicates or flapping the interface.

An `update` only merges, though. It would not have removed an extra address that someone added in between; only a `replace` at the right scope does that (Part 2). Atomic multi-path `Set`, `replace` for drift-free subtrees, and idempotence together make unattended network automation safe to retry.

<details class="deeper"><summary>Going deeper: gNMI vs NETCONF and RESTCONF</summary>

Three model-driven protocols share the same YANG models:
- **Network Configuration Protocol (NETCONF)** (RFC 6241): runs over SSH (port 830) using Extensible Markup Language (XML); supports explicit candidate locking, `validate`, `confirmed-commit`, and rollback.
- **RESTCONF** (RFC 8040): maps YANG paths onto standard HTTP or HTTP Secure (HTTPS) verbs (`GET`, `PUT`, `PATCH`, `DELETE`) with JSON or XML.
- **gNMI**: runs over gRPC and HTTP/2 with Protocol Buffers and `JSON_IETF`; unifies configuration (`Get`/`Set`) and high-speed streaming telemetry (`Subscribe`) in one protocol.

</details>

```quiz
question: "You run the same multi-path gnmic set twice. What does the second call do?"
choices:
  - text: "Returns OK and leaves r1 exactly as after the first call"
    correct: true
    why: "The Set describes desired values; applying them again changes nothing."
  - text: "Fails as a duplicate"
    why: "gNMI Set isn't a create-only operation; repeats are fine."
  - text: "Adds a second address to lo1.0"
    why: "The address is a keyed list entry, so the same key means the same entry."
```

```quiz
question: "Why send lo1 and its network-instance binding in one Set?"
choices:
  - text: "They're applied as one transaction, so the leafref is satisfied and nothing is half-done"
    correct: true
    why: "Separately, the binding would fail before the subinterface existed."
  - text: "gNMI allows only one Set per session"
    why: "A session can send many Sets; one is chosen for atomicity."
  - text: "It saves a TLS handshake"
    why: "Both would share the connection anyway; atomicity is the point."
```

## Implementation notes

- **SR Linux gNMI server per network-instance.** SR Linux separates management services by `network-instance`: containerlab enables `grpc-server mgmt` on `mgmt` by default, so reaching gNMI over a routed data interface (`e1-1` in `default`) requires adding a `grpc-server` bound to `network-instance default`.
- **SR Linux 25.10 gNMI version and encodings.** SR Linux 25.10 advertises gNMI `0.10.0` and standard encodings `JSON_IETF`, `PROTO`, and `ASCII` (plus Nokia vendor-specific encoding IDs `42`–`50`, `52` and `53`). Plain `JSON` and `BYTES` are not advertised.
- **SR Linux `JSON_IETF` keys.** When sending native SR Linux paths without an OpenConfig prefix, SR Linux accepts unprefixed `JSON_IETF` keys inside the target subtree (`{"admin-state":"enable", ...}`), while strictly enforcing RFC 7951 types (strings for 64-bit counters, booleans for flags, arrays for YANG lists).
- **Replace scope.** Replacing a container (`/ipv4`) is portable across gNMI implementations; replacing a bare list path without a key behaves differently across vendors, so prefer targeting the enclosing container or keyed list entry.

## Summary

- You opened the gNMI server on a router to an automation host, then discovered its models and read
  configuration and state as structured data.
- gNMI gives a program four typed operations: Capabilities, Get, Set and Subscribe. They run over
  gRPC on one encrypted connection.
- A read names its view. Asking for a state value from the configuration view returned an error,
  because that value does not exist in running.
- An update merged into the address list and left the stale address in place. A replace of the same
  container removed it.
- A replace changes only what is under the path it names, so the scope you choose decides what it
  can delete.
- You created a loopback and bound it to its network instance, two branches of the tree, as one
  transaction. If any operation breaks the schema, the whole request is rolled back.
- Sending the same request again left the router in the same state, with no duplicates. That makes a
  retry safe.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| gNMI | A dedicated API for programs, built on gRPC | gNMI over gRPC: why not SSH and CLI? |
| Target | The router that answers gNMI requests | Capabilities, Get, and JSON_IETF encoding |
| gRPC | A remote procedure call framework that carries binary messages over HTTP/2 | gNMI over gRPC: why not SSH and CLI? |
| Capabilities | Asks which gNMI version, models and encodings the target supports | Capabilities, Get, and JSON_IETF encoding |
| Get | Reads one or more paths from a chosen view: configuration, state or both | Capabilities, Get, and JSON_IETF encoding |
| JSON_IETF | The JSON encoding of YANG data that RFC 7951 defines | Capabilities, Get, and JSON_IETF encoding |
| Set | Changes configuration in a single atomic transaction | Capabilities, Get, and JSON_IETF encoding |
| Update | Merges your values into the existing tree and leaves the rest | Atomic Set: delete, replace, update, and idempotence |
| Replace | Makes a subtree match the payload exactly, deleting what is missing from it | Atomic Set: delete, replace, update, and idempotence |
| Idempotence | Applying the same request once or ten times leaves the router in the same state | Atomic Set: delete, replace, update, and idempotence |
| Replace scope | How high in the tree the path points, which decides what a replace can delete | Part 2 — Atomic Set: update versus replace |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check auto-gnmi
```

## Further consideration

1. A `SetRequest` contains a `--delete` for an old static route, a `--replace` for a prefix list, and an `--update` for a neighbor description. In what order does the gNMI server execute them, and why does the specification fix that order?
2. Replacing `/interface[name=ethernet-1/2]` when you only meant to replace `/interface[name=ethernet-1/2]/subinterface[index=0]/ipv4` can wipe out the interface's description, Maximum Transmission Unit (MTU), and other subinterfaces. How do you choose the right replace boundary?
3. Why is `--skip-verify` acceptable in a local lab but dangerous in production? What attack does proper TLS certificate verification prevent?
4. Compare pushing a 50-router change with `gnmic set` (atomic per router) against a human pasting CLI commands over SSH. What failure modes does gNMI eliminate, and what failure modes remain across *multiple* routers?

## Background

**gNMI.** The specification names its contributors: Paul Borman, Marcus Hines, Carl Lebsack, Chris
Morrow, Anees Shaikh, Rob Shakir, Wen Bo Li and Darren Loher; the version this lab's router reports,
0.10.0, is dated May 25, 2023
([gNMI specification](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md)).

**gRPC.** gNMI's transport has a history too. Google had used a general-purpose RPC system called
Stubby to connect the microservices in its data centers for over a decade. In March 2015 it decided
to build the next version of Stubby and make it open source, and the result was gRPC
([About gRPC](https://grpc.io/about/)).

## Reference

- [OpenConfig gNMI Specification §2.2.2, §2.3, §2.5, §3.1–§3.4](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md): `PathElem` wire encoding, `Capabilities`, `Get`, `Set`, operation ordering (`delete` → `replace` → `update`), the `Encoding` enum, and atomicity (Concepts, Parts 1–3).
- [RFC 7951](https://www.rfc-editor.org/rfc/rfc7951.html): JSON Encoding of Data Modeled with YANG (`JSON_IETF`) (Concepts, Parts 1–2).
- [OpenConfig home page](https://www.openconfig.net/): an open source project led by an Operator Working Group, with contributions from operators, equipment vendors and the wider community (Concepts: why not SSH and CLI).
- [OpenConfig gNMI Specification, front matter](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md): contributors list; version 0.10.0, dated May 25, 2023 (Background).
- [About gRPC](https://grpc.io/about/), "The story behind gRPC": Stubby, used for over a decade; the March 2015 decision to build its next version as open source (Background).
- Live output from this lab (SR Linux 25.10, Dec 2026): `gnmic capabilities` (gNMI `0.10.0`; encodings `JSON_IETF`, `PROTO`, `ASCII`, then vendor IDs `52`, `42`–`50`, `53`), the Task 1–3 `get` and `set` results (Part 1).
- [Nokia SR Linux gNMI / gRPC Server Documentation](https://documentation.nokia.com/srlinux/): `system grpc-server` configuration per `network-instance` and `tls-profile` (Part 1).
- [Nokia SR Linux 25.7 System Management: gNMI](https://documentation.nokia.com/srlinux/25-7/books/system-mgmt/gnmi.html): Set as one transaction in a private exclusive candidate named `gnmirpc-<n>`, failing while another exclusive session is active (Part 3, Going deeper).
- [Nokia SR Linux 21.11 data model reference: system](https://documentation.nokia.com/srlinux/21-11/Data_Model_Reference/srl_nokia-system.html): commit records with user and type (Going deeper).
- [gnmi.proto](https://github.com/openconfig/gnmi/blob/master/proto/gnmi/gnmi.proto): `GetRequest.DataType` (`ALL` is value 0, the default), including `OPERATIONAL` (Part 1); field numbers of `GetRequest` (prefix 1, path 2, type 3, encoding 5), `Path.elem` 3, `PathElem` name 1 and key 2, `DataType` and `Encoding` values (Going deeper: bytes).
- [Protocol Buffers field presence](https://protobuf.dev/programming-guides/field_presence/): in proto3 (which `gnmi.proto` uses) a field with implicit presence isn't serialized at its default value (Going deeper: bytes)
- [Protocol Buffers encoding guide](https://protobuf.dev/programming-guides/encoding/): tag `(field_number << 3) | wire_type`, `LEN` and `VARINT` records, maps as repeated key/value entries (Going deeper: bytes)
- [gRPC over HTTP2 protocol](https://github.com/grpc/grpc/blob/master/doc/PROTOCOL-HTTP2.md): request headers (`:method POST`, `:path /<service>/<method>`, `content-type: application/grpc`), 5-byte message prefix, `grpc-status` trailers (Going deeper).
- [RFC 9113 §3.2, §3.4](https://www.rfc-editor.org/rfc/rfc9113.html#section-3): HTTP/2 over TLS with ALPN `h2`, the 24-octet client connection preface (Going deeper).
- [gnmic Command Reference](https://gnmic.openconfig.net/): `capabilities`, `get`, and `set` (`--update-path`, `--replace-path`, `--skip-verify`) (Parts 1–3).
