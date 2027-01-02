<!-- only: srl -->
# gNMI get and set
<!-- /only -->
<!-- only: frr -->
# Model-driven get and set over SSH (no gNMI)
<!-- /only -->

## Introduction

**What gNMI is.** A router's Yet Another Next Generation (YANG) tree is only useful to a program if
the program can reach it over the network. The gRPC Network Management Interface (gNMI) is a
protocol for exactly that. It is published by OpenConfig, an open source project led by an Operator
Working Group of network operators ([OpenConfig](https://www.openconfig.net/)), and it was built for
configuration and telemetry
([gNMI specification](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md),
introduction). A program asks a router what it supports, reads paths with `Get`, and changes them
with `Set`, instead of typing commands and parsing the replies.

**Where it came from.** `auto-reading-gnmi-telemetry` tells how network operators pushed for gNMI
and how it reached the Internet Engineering Task Force (IETF) as a draft. The specification names
its contributors: Paul Borman, Marcus Hines, Carl Lebsack, Chris Morrow, Anees Shaikh, Rob Shakir,
Wen Bo Li and Darren Loher. Its version 0.10.0 is dated May 25, 2023
([gNMI specification](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md)).

**Where this lab fits.** It is the module's second lab, after `auto-yang` and the reading
`auto-reading-gnmi-telemetry`, and it is about `Get` and `Set`; `auto-telemetry` covers the fourth
operation, `Subscribe`. The SR Linux version uses gNMI itself. The FRR version, `auto-gnmi-frr`,
learns the same operations over Secure Shell (SSH), because FRR has no gNMI server.

## Before you start

<!-- only: srl -->
- `auto-yang`: Yet Another Next Generation (YANG) trees, paths, `running` versus `state` datastores, and atomic transactions.
- `auto-reading-gnmi-telemetry`: deeper dive into the gNMI protocol stack, `JSON_IETF` encoding rules, `SetRequest` execution order, and idempotence.
<!-- /only -->
<!-- only: frr -->
- `auto-yang-frr`: Yet Another Next Generation (YANG) trees, paths, `running` versus operational datastores, and atomic transactions in FRRouting (FRR).
- `auto-reading-gnmi-telemetry`: deeper dive into the gRPC Network Management Interface (gNMI) protocol stack, `JSON_IETF` encoding rules, `SetRequest` execution order, and idempotence.
<!-- /only -->
- `auto-primer`: overview of gNMI operations (`Capabilities`, `Get`, `Set`, `Subscribe`).

## Scenario

<!-- only: srl -->
An automation controller, `ctrl`, sits on the management Local Area Network (LAN) (`192.168.1.0/24`) with Nokia SR Linux router `r1`. `r1` peers with `r2` over `10.0.1.0/31`. Both routers run SR Linux because it exposes its full YANG model over a built-in gRPC Network Management Interface (gNMI) server. FRRouting (FRR) does not ship a native gNMI server.
<!-- /only -->
<!-- only: frr -->
An automation host, `ctrl`, sits on the management Local Area Network (LAN) (`192.168.1.0/24`) with FRR router `r1`. `r1` peers with `r2` over `10.0.1.0/31`.
<!-- /only -->

<!-- only: srl -->
Right now, `r1` has gNMI listening only on its out-of-band management instance, not on `network-instance default` where `ctrl` sits. Also, `r1`'s loopback `lo0.0` carries a stale Internet Protocol (IP) version 4 (IPv4) address, `10.255.99.1/32`, next to its intended address `10.255.10.1/32`. A previous manual change left it behind.
<!-- /only -->
<!-- only: frr -->
**What this lab does not run.** The Nokia SR Linux version of this lab uses gNMI: gRPC, the `gnmic` client, and Transport Layer Security (TLS) on port `57400`. FRR 10.4 has no gNMI server, and no open-source gNMI server for FRR exists, so none of that runs here.
<!-- /only -->

<!-- only: srl -->
In this lab you expose SR Linux's gNMI server to `ctrl`, which runs a command-line gNMI client called gnmic ([gnmic](https://gnmic.openconfig.net/)), and discover its schemas with `Capabilities`. You read configuration and state with `Get`. You use `replace` to wipe out the stale address that `update` leaves behind. Finally, you create a new loopback atomically and idempotently with a single `Set`.
<!-- /only -->
<!-- only: frr -->
What FRR *does* have is the thing gNMI is a doorway into. Its management daemon, `mgmtd`, holds a YANG-modeled configuration with candidate and running datastores. It takes edits with `merge` and `replace` semantics, and it commits them as transactions. In this lab `ctrl` reaches `mgmtd` over Secure Shell (SSH) instead of gRPC. You learn the gNMI ideas on that real machinery: discover, get by type, update versus replace, atomic multi-path set, and idempotence. A mapping table shows exactly how each step would look in gNMI.

Right now, `r1`'s SSH server listens only on its out-of-band management port, not on the LAN where `ctrl` sits, and `ctrl`'s key is not yet trusted. Also, `r1`'s loopback `lo0` carries a stale Internet Protocol (IP) version 4 (IPv4) address, `10.255.99.1/32`, next to its intended address `10.255.10.1/32`. A previous manual change left it behind.

In this lab you open `r1`'s management Application Programming Interface (API) to `ctrl` and discover its YANG modules. You read configuration and state as YANG JavaScript Object Notation (JSON). You use `replace` to wipe out the stale address that `merge` leaves behind. Finally, you create a new loopback plus a static route atomically and idempotently with a single set.
<!-- /only -->

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
<!-- only: srl -->
| `ctrl` | automation host (`gnmic`) | — | `eth1` `192.168.1.10/24` → `r1` |
| `r1` | gNMI target (SR Linux) | `system0` `10.255.0.1/32`; `lo0` `10.255.10.1/32`, `10.255.99.1/32` (stale); `lo1` `10.255.20.1/32` (Task 3) | `e1-1` `192.168.1.1/24` → `ctrl`; `e1-2` `10.0.1.0/31` → `r2` |
| `r2` | peer router (SR Linux) | `system0` `10.255.0.2/32` | `e1-1` `10.0.1.1/31` → `r1` |
<!-- /only -->
<!-- only: frr -->
| `ctrl` | automation host (`frr-api` over SSH) | — | `eth1` `192.168.1.10/24` → `r1` |
| `r1` | managed router (FRR) | `lo` `10.255.0.1/32`; `lo0` `10.255.10.1/32`, `10.255.99.1/32` (stale); `lo1` `10.255.20.1/32` (Task 3) | `eth1` `192.168.1.1/24` → `ctrl`; `eth2` `10.0.1.0/31` → `r2` |
| `r2` | peer router (FRR) | `lo` `10.255.0.2/32` | `eth1` `10.0.1.1/31` → `r1` |
<!-- /only -->

## Concepts for this lab

<!-- only: srl -->
### gNMI over gRPC: why not SSH and CLI?
<!-- /only -->
<!-- only: frr -->
### What gNMI is, and what stands in for it here
<!-- /only -->

<!-- only: srl -->
In `auto-yang` you walked SR Linux's YANG tree by hand in the Command-Line Interface (CLI). A program could drive the same tree over Secure Shell (SSH), but it would still have to deal with terminal framing built for humans, mixed in with the structured data. gNMI gives programs a dedicated Application Programming Interface (API) instead. It is built on **gRPC**, a Remote Procedure Call (RPC) framework. From the top down, gRPC carries binary Protocol Buffers messages over Hypertext Transfer Protocol (HTTP) version 2. HTTP/2 is encrypted with Transport Layer Security (TLS) and runs over Transmission Control Protocol (TCP), commonly on port `57400`. For the full protocol walkthrough, see `auto-reading-gnmi-telemetry`.
<!-- /only -->
<!-- only: frr -->
In `auto-yang-frr` you walked FRR's YANG tree by hand in the Command-Line Interface (CLI). Programs need the same tree over the network. gNMI gives them a dedicated API built on **gRPC**, a Remote Procedure Call (RPC) framework. From the top down, gRPC carries binary Protocol Buffers messages over Hypertext Transfer Protocol (HTTP) version 2. HTTP/2 is encrypted with TLS and runs over Transmission Control Protocol (TCP), commonly on port `57400`. For the full protocol walkthrough, see `auto-reading-gnmi-telemetry`.
<!-- /only -->

<!-- only: srl -->
```mermaid
block-beta
  columns 1
  A["gNMI RPCs (Capabilities · Get · Set · Subscribe)"]
  B["gRPC + Protocol Buffers framing"]
  C["HTTP/2 (multiplexed streams)"]
  D["TLS (encryption + certificates)"]
  E["TCP port 57400 / IP"]
```
<!-- /only -->
<!-- only: frr -->
```mermaid
block-beta
  columns 2
  A["gNMI RPCs (Capabilities · Get · Set · Subscribe)"] A2["frr-api: capabilities · get · set"]
  B["gRPC + Protocol Buffers framing"] B2["vtysh commands (show mgmt, mgmt edit, mgmt commit)"]
  C["HTTP/2 (multiplexed streams)"] C2["SSH channel (one per request)"]
  D["TLS (encryption + certificates)"] D2["SSH encryption + host and user keys"]
  E["TCP port 57400 / IP"] E2["TCP port 22 / IP"]
```
<!-- /only -->

<!-- only: srl -->
HTTP/2 multiplexes many independent requests and streams over one long-lived TCP/TLS connection. So a controller can send `Get`, `Set` and streaming subscriptions without paying for a new handshake every time. TLS encrypts both credentials and payloads. In production, the client verifies the router's X.509 certificate against a Certificate Authority (CA). In this isolated lab, the client option `--skip-verify` accepts the self-signed certificate while keeping encryption on.
<!-- /only -->
<!-- only: frr -->
The left column is gNMI's stack; the right column is what this lab uses. The bottom three layers do the same jobs: a reliable connection, encryption, and proof of identity. SSH checks identity with keys, just as TLS checks certificates:
<!-- /only -->

<!-- only: srl -->
gNMI is not an Internet Engineering Task Force (IETF) Request for Comments (RFC). It is published by OpenConfig, an open source project led by an Operator Working Group of network operators, with contributions from equipment vendors and others ([OpenConfig](https://www.openconfig.net/)). Because the specification carries a version number, a client can learn which one a router implements from its Capabilities answer, as Part 1 shows.

<details class="deeper"><summary>Going deeper: where gRPC came from</summary>

gNMI's transport has a history too. Google had used a general-purpose RPC system called
Stubby to connect the microservices in its data centers for over a decade. In March 2015 it decided
to build the next version of Stubby and make it open source, and the result was gRPC
([About gRPC](https://grpc.io/about/)).

</details>
<!-- /only -->
<!-- only: frr -->
- `ctrl` verifies `r1`'s **host key**. The first time `ctrl` connects, it records the key in `~/.ssh/known_hosts`; from then on it refuses a different one.
- `r1` verifies `ctrl`'s **user key**.

The difference is above that: gNMI's RPCs are a typed, vendor-neutral contract, while `vtysh` commands are FRR's own. `ctrl` carries a 45-line Bash client, `frr-api`, that turns three gNMI-style operations into those commands. You will read all of it in Part 1.

The other real difference is efficiency. HTTP/2 multiplexes many requests and streams over one long-lived connection, so a gNMI controller pays one handshake. `frr-api` opens a fresh SSH connection per request. For three routers that doesn't matter; for three thousand it does, which is one reason gNMI exists.

The two transports were built for different users. SSH began as a secure replacement for remote login tools. Tatu Ylönen first published SSH on the Internet in July 1995, and his 1996 paper describes
it as a replacement for rsh, rlogin, rcp, rdist and telnet
([Ylönen, "SSH - Secure Login Connections over the Internet"](https://www.usenix.org/legacy/publications/library/proceedings/sec96/full_papers/ylonen/ylonen.ps)).
The Internet Engineering Task Force (IETF) standardized the protocol later; its architecture
document, Request for Comments (RFC) 4251, is dated January 2006 ([RFC 4251](https://www.rfc-editor.org/rfc/rfc4251.html)).

gNMI is much newer. It is published by OpenConfig, an open source project led by an Operator Working Group of network operators ([OpenConfig](https://www.openconfig.net/)), and it was built for configuration and telemetry ([gNMI specification](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md), introduction). SSH, by contrast, is a general secure channel: any command can run inside it, including one that prints JSON, and that is how this lab uses it.
<!-- /only -->

### Capabilities, Get, and JSON_IETF encoding

gNMI defines four RPCs (OpenConfig gNMI specification §3):

<!-- only: srl -->
- **`Capabilities`** (§3.2): asks the target what it supports: the gNMI version, the YANG modules (with organization and revision) and the value encodings. On SR Linux 25.10, `Capabilities` reports gNMI `0.10.0`, its loaded `srl_nokia-*` and Internet Engineering Task Force (IETF) modules, and the standard encodings `JSON_IETF`, `PROTO` and `ASCII` (plus vendor-specific encoding IDs).
- **`Get`** (§3.3): fetches one or more paths from a chosen view: `CONFIG` (running configuration only), `STATE` (read-only operational state) or `ALL` (both merged). The specification also defines `OPERATIONAL`, a subset of `STATE`, and makes `ALL` the default when no type is given.
<!-- /only -->
<!-- only: frr -->
- **`Capabilities`** (§3.2): asks the target which gNMI version, YANG modules (with organization and revision), and value encodings it supports.
- **`Get`** (§3.3): fetches one or more paths from a chosen view: `CONFIG` (running configuration only), `STATE` (read-only operational state), or `ALL` (both merged).
<!-- /only -->
- **`Set`** (§3.4): modifies configuration in a single atomic transaction.
<!-- only: srl -->
- **`Subscribe`** (§3.5): streams telemetry updates (covered in `auto-telemetry`).
<!-- /only -->
<!-- only: frr -->
- **`Subscribe`** (§3.5): streams telemetry updates (covered in `auto-telemetry-frr`).
<!-- /only -->

<!-- only: srl -->
Values in `Get` and `Set` travel in a chosen **encoding**. **`JSON_IETF`** is JavaScript Object Notation (JSON) as Request for Comments (RFC) 7951 (*JSON Encoding of Data Modeled with YANG*) defines it: JSON whose keys match YANG names, with the rules `auto-yang` showed:
<!-- /only -->
<!-- only: frr -->
Values in `Get` and `Set` travel in a chosen **encoding**. **`JSON_IETF`** follows Request for Comments (RFC) 7951 (*JSON Encoding of Data Modeled with YANG*). It is JSON whose keys match YANG names, with the rules `auto-yang-frr` showed:
<!-- /only -->

- keys carry a `module-name:` prefix when they cross namespaces;
- YANG lists become JSON arrays;
- 64-bit integer counters become JSON strings (RFC 7951 §6.1), so JavaScript parsers never lose precision.

<!-- only: srl -->
On the wire, gNMI does not send a path as one text string. A `Path` is a structured Protocol Buffers message (OpenConfig gNMI specification §2.2.2). It is a list of `PathElem` entries, each holding a node `name` and an optional `key` map. For example, `/interface[name=lo0]/subinterface[index=0]/ipv4` travels as three elements: `interface` with key `name=lo0`, `subinterface` with key `index=0`, and `ipv4` with no keys. A request can also attach a shared `prefix`, so several paths under the same subtree don't repeat their common ancestors.
<!-- /only -->
<!-- only: frr -->
FRR's `mgmtd` speaks exactly this encoding (and Extensible Markup Language (XML)). So every JSON block in this lab is what a `JSON_IETF` reply would carry.
<!-- /only -->

<!-- only: srl -->
A `GetRequest` pairs one or more `Path` messages with a data `type` (`CONFIG`, `STATE` or `ALL`) and an `encoding` (`JSON_IETF`). The router replies with a `GetResponse` holding `Notification` messages. Each one is stamped with a 64-bit nanosecond `timestamp` from the router's own clock. Each carries an `Update` with the matched path and its typed value.
<!-- /only -->
<!-- only: frr -->
On the wire, gNMI does not send a path as one text string. A `Path` is a structured message (gNMI specification §2.2.2). It is a list of `PathElem` entries, each a node `name` plus an optional `key` map. So `/interface[name=lo0]/...` travels as an element `interface` with key `name=lo0`, and so on. FRR's `mgmtd` takes the same path as an XPath string: `/frr-interface:lib/interface[name="lo0"]`.

A `GetResponse` carries `Notification` messages. Each one is stamped with a 64-bit nanosecond `timestamp` from the router's own clock, and carries an `Update` with the matched path and its typed value. `mgmtd`'s replies carry the data but no timestamp; in Part 1 you will see what that costs.
<!-- /only -->

### Atomic Set: delete, replace, update, and idempotence

A single gNMI `SetRequest` can bundle any combination of three operations (gNMI spec §3.4 and §3.4.1):

<!-- only: srl -->
1. **`delete`**: removes the listed paths first.
<!-- /only -->
<!-- only: frr -->
1. **`delete`**: removes the listed paths.
<!-- /only -->
2. **`replace`**: overwrites the entire subtree at each path. Anything under that path that is missing from your payload is deleted.
3. **`update`**: merges your leaves into the existing tree, leaving sibling entries untouched.

<!-- only: srl -->
Whatever order you list them in on the command line, the target **always** runs `delete`, then `replace`, then `update`. It commits all of them as one **atomic transaction**. If any operation breaks the YANG schema (such as a broken `leafref`), the target rejects the entire `SetRequest` and rolls back every change in it.
<!-- /only -->
<!-- only: frr -->
The target executes `delete`, then `replace`, then `update`, and commits all of them as one **atomic transaction**. If any operation violates the YANG schema, the target rejects the entire `SetRequest`.
<!-- /only -->

<!-- only: srl -->
```mermaid
flowchart LR
  REQ["SetRequest<br/>(one RPC)"] --> D["1. delete"]
  D --> R["2. replace"]
  R --> U["3. update"]
  U --> V{"YANG<br/>valid?"}
  V -->|no| RB["Rollback all<br/>return error"]
  V -->|yes| OK["Commit atomically<br/>return SetResponse"]
```
<!-- /only -->
<!-- only: frr -->
FRR's `mgmt edit` has the same verbs, under the names that the Network Configuration Protocol (NETCONF), RFC 6241, gave them:
<!-- /only -->

<!-- only: srl -->
**Idempotence** means that applying the same `SetRequest` once or ten times leaves the router in exactly the same state. `replace` declares the complete desired subtree, and `update` on keyed paths creates or overwrites entries by their key. So a controller can safely retry a timed-out `Set` without creating duplicates or flapping interfaces.
<!-- /only -->
<!-- only: frr -->
- `merge` is gNMI's `update`;
- `replace` is `replace`;
- `delete` and `remove` both delete. `delete` fails if the data isn't there; `remove` doesn't.
<!-- /only -->

<!-- only: srl -->
A small example shows the difference between `update` and `replace`. Picture a container whose list holds two entries, A and B, and a payload that lists only A. An `update` on the container merges A into the list, so B stays. A `replace` on the same container makes it match the payload exactly, so B is deleted. Part 2 runs both on `r1`'s loopback.
<!-- /only -->
<!-- only: frr -->
`frr-api set` stages every edit you give it, in the order you give it, then commits once.
<!-- /only -->

<!-- only: srl -->
Behind the scenes, SR Linux runs every `SetRequest` inside its own private, exclusive candidate, named `gnmirpc-<n>`. So a Set fails if another session holds an exclusive candidate at that moment. Validation works as it does in the CLI. Suppose a multi-path `SetRequest` creates `/interface[name=lo1]` but binds a non-existent `/network-instance[name=default]/interface[name=lo9.0]`. The YANG `leafref` check fails, `r1` rolls back the entire RPC, and `lo1` is never created.
<!-- /only -->
<!-- only: frr -->
```mermaid
flowchart LR
  REQ["frr-api set<br/>(one request)"] --> E1["stage edit 1"]
  E1 --> E2["stage edit 2 …"]
  E2 --> V{"every edit<br/>accepted?"}
  V -->|no| RB["mgmt commit abort<br/>nothing committed"]
  V -->|yes| OK["mgmt commit apply<br/>one transaction"]
```
<!-- /only -->

<!-- only: srl -->
## Part 1 — Capabilities and Get over gRPC
<!-- /only -->
<!-- only: frr -->
**Idempotence** means that applying the same request once or ten times leaves the router in exactly the same state. `replace` declares the complete desired subtree, and `merge` on keyed list entries creates or overwrites entries by their key. So a controller can safely retry a timed-out request without creating duplicates or flapping interfaces. `mgmtd` makes this visible: a commit that changes nothing is not recorded in `show mgmt commit-history`.

A small example shows the difference between `merge` and `replace`. Picture a container whose list holds two entries, A and B, and a payload that lists only A. A `merge` of the container adds A (already there), so B stays. A `replace` of the same container makes it match the payload exactly, so B is deleted. Part 2 runs both on `r1`'s `lo0`, whose addresses sit in the `ipv4-addrs` list inside its `frr-zebra:zebra` container.

### The mapping, step by step

| What you want | gNMI (SR Linux version) | This lab (`frr-api`) | What `r1` runs |
|---|---|---|---|
| Discover models | `Capabilities` | `frr-api capabilities` | `show yang module zebra`, `show yang module staticd` |
| Read config | `Get` `type: CONFIG` | `frr-api get config XPATH` | `show mgmt datastore-contents running xpath XPATH json` |
| Read state | `Get` `type: STATE` | `frr-api get state XPATH` | `show mgmt get-data XPATH` |
| Read both | `Get` `type: ALL` | `frr-api get all XPATH` | `show mgmt get-data XPATH with-config` |
| Merge | `Set` `update` | `frr-api set merge XPATH JSON` | `mgmt edit merge XPATH JSON` |
| Replace | `Set` `replace` | `frr-api set replace XPATH JSON` | `mgmt edit replace XPATH JSON` |
| Delete | `Set` `delete` | `frr-api set delete XPATH` | `mgmt edit delete XPATH` |
| Commit atomically | implicit in one `Set` | implicit in one `frr-api set` | `mgmt commit apply` (or `abort`) |

## Part 1 — Discover and get over SSH
<!-- /only -->

### Discovering what a router speaks before touching it

<!-- only: srl -->
A controller managing mixed hardware cannot guess which YANG modules or encodings a router supports. The `Capabilities` RPC answers that question. The client connects over TCP/TLS and sends an empty `CapabilityRequest`. It gets back the exact gNMI version, the supported encodings, and the list of YANG models with their revisions.
<!-- /only -->
<!-- only: frr -->
A controller managing mixed hardware cannot guess which YANG modules or encodings a router supports, so it asks first. Once it knows the target has `frr-interface` and `frr-zebra`, it can read any path straight into structured JSON. There is no screen-scraping and no regular expression, and you choose explicitly between configuration and state.
<!-- /only -->

<!-- only: srl -->
Once the client knows the target speaks `JSON_IETF`, `Get` reads any YANG path straight into structured JSON. There is no screen-scraping and no regular expression, and you choose explicitly between `--type config` and `--type state`.
<!-- /only -->
<!-- only: frr -->
Try it before Task 1, from `ctrl`:
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
```bash on:ctrl
ssh r1 "vtysh -c 'show version'"
```
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
```text
ssh: connect to host 192.168.1.1 port 22: Connection refused
```
<!-- /only -->

<!-- only: srl -->
**Predict:** If you run `gnmic get --type config` versus `--type state` on `/interface[name=ethernet-1/2]/oper-state`, what will each request return?
<!-- /only -->
<!-- only: frr -->
`ctrl`'s `~/.ssh/config` sets three things. `r1` means user `netops` at `192.168.1.1`. A new host key is trusted on first sight (`StrictHostKeyChecking accept-new`). SSH's own chatter is kept quiet (`LogLevel ERROR`), so only `r1`'s answer comes back. Nothing on `r1` is listening there. On `r1`, look at why:
<!-- /only -->

<!-- only: srl -->
**Task 1.** On `r1`, enable a gRPC server named `default` bound to `network-instance default` on TCP port `57400`, serving `gnmi` with the container's `clab-profile` TLS profile.
<!-- /only -->
<!-- only: frr -->
```bash on:r1
cat /etc/ssh/sshd_config
ss -tlnp | grep :22
```
<!-- /only -->

<!-- only: srl -->
```on:r1
enter candidate
set / system grpc-server default admin-state enable
set / system grpc-server default network-instance default
set / system grpc-server default port 57400
set / system grpc-server default services [ gnmi ]
set / system grpc-server default tls-profile clab-profile
commit now
```
<!-- /only -->
<!-- only: frr -->
```text
# r1's SSH server. It listens only where a ListenAddress line says.
ListenAddress 172.20.20.9
PasswordAuthentication no
KbdInteractiveAuthentication no
PubkeyAuthentication yes
PermitRootLogin no
LISTEN 0      128      172.20.20.9:22         0.0.0.0:*    users:(("sshd",pid=135,fd=3))
```
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
`sshd` listens only on `eth0`, the out-of-band management network (your address may differ). That is the same situation the SR Linux version starts from: the API server is up, just not where `ctrl` can reach it. Passwords are off (`PasswordAuthentication no`): only keys get in.
<!-- /only -->

<!-- only: srl -->
Now query `r1` from `ctrl` with `gnmic`. (The `--skip-verify` flag accepts the lab's self-signed TLS certificate and still encrypts the session.) Or run **gNMI Capabilities on r1** and **gNMI Get r1 ethernet-1/2 state** from **Tests**:
<!-- /only -->
<!-- only: frr -->
```show
title: Discover and get over SSH (TCP 22)
text: "Live: SSH traffic on ctrl–r1 (TCP 22) once Task 1 opens r1's API to the LAN."
live:
  link: ctrl:eth1
  filter: tcp port 22
  label: "SSH (encrypted)"
  color: "#1c7ed6"
simulate:
  - caption: "ctrl opens an SSH session to r1 on TCP port 22; each side proves its identity with a key."
    send:
      - {from: ctrl, to: r1, label: "SSH key exchange", color: "#1c7ed6"}
    ports: {r1:eth1: {text: "sshd :22", tone: info}}
  - caption: "ctrl asks for the YANG modules; r1's vtysh answers with module names and revisions."
    send:
      - {from: ctrl, to: r1, label: "show yang module", color: "#1c7ed6"}
      - {from: r1, to: ctrl, label: "models + revisions", color: "#2b8a3e", at: 0.7}
  - caption: "ctrl reads /frr-interface:lib/interface[name=eth2] state; r1 returns YANG JSON."
    send:
      - {from: ctrl, to: r1, label: "get state eth2", color: "#e8590c"}
      - {from: r1, to: ctrl, label: "JSON (RFC 7951)", color: "#c2255c", at: 0.7}
    ports: {r1:eth1: {text: "API active", tone: ok}}
```
<!-- /only -->

<!-- only: srl -->
```bash on:ctrl
gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify capabilities | head -25
gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify capabilities | grep -A 5 "supported encodings"
gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify get \
  --encoding json_ietf --type state \
  --path /interface[name=ethernet-1/2]/oper-state
```
<!-- /only -->
<!-- only: frr -->
**Predict:** `frr-api get config` reads the running datastore. What will it return for `eth2`'s `state/mtu`, a `config false` leaf, and what will `get state` return for the same path?

**Task 1.** On `r1`, open the management API to `ctrl`: authorize `ctrl`'s public key for the `netops` account, and make `sshd` also listen on `192.168.1.1`.

`ctrl`'s public key is in `/root/.ssh/id_ed25519.pub` on `ctrl`. On `r1`:

```bash on:r1
mkdir -p /home/netops/.ssh
echo 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKSdruR2VEcFdxBmOeNoTFh7Kokr+fM7Crcp1TYRdcdn netops@ctrl' > /home/netops/.ssh/authorized_keys
chown -R netops:netops /home/netops/.ssh
chmod 700 /home/netops/.ssh
chmod 600 /home/netops/.ssh/authorized_keys
sed -i '1a ListenAddress 192.168.1.1' /etc/ssh/sshd_config
kill -HUP "$(cat /run/sshd.pid)"
```

```vendors
sros:
  cmd: |
    # SR OS: NETCONF (over SSH) is its model-driven API
    configure private
    configure system { management-interface netconf admin-state enable }
    configure system { security user-params local-user user "netops" access netconf true }
    commit
  doc: https://documentation.nokia.com/sr/23-10-1/books/peering-quick-reference/additional-system-configuration.html
junos:
  cmd: |
    # NETCONF over SSH, on port 830 by default
    set system services netconf ssh
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/mc-lag/topics/topic-map/mc-lag-feature-additional-concepts.html
ios-xe:
  cmd: |
    configure terminal
    netconf-yang
    end
    show netconf-yang sessions
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/prog/configuration/1718/b-1718-programmability-cg/m_1718_prog_yang_netconf.html
```

`kill -HUP` tells `sshd` to reread its configuration. The `netops` account belongs to the `frrvty` group, which is what lets it run `vtysh`. Now, from `ctrl`, run one command on `r1`'s API by hand:

```bash on:ctrl
ssh r1 "vtysh -c 'show version'"
```

```text
FRRouting 10.4.1_git (r1) on Linux(6.8.0-151-generic).
Copyright 1996-2005 Kunihiro Ishiguro, et al.
configured with:
    '--prefix=/usr' '--sysconfdir=/etc' '--localstatedir=/var' ...
```

That is the whole transport: SSH carries a `vtysh -c` command and brings back its output. Now read the client that wraps it, then discover `r1`'s models, or run **r1's YANG modules (capabilities)** from **Tests**:

```bash on:ctrl
cat /usr/local/bin/frr-api
frr-api capabilities
```

```text
 Flags: I - Implemented, D - Deviated

 Module                   Version  Revision    Flags  Namespace
 ----------------------------------------------------------------------------------------------------------
 ietf-yang-metadata       1.0      2016-08-05         urn:ietf:params:xml:ns:yang:ietf-yang-metadata
 yang                     1.1      2022-06-16  I      urn:ietf:params:xml:ns:yang:1
 ...
 frr-interface            1.1      2020-02-05  I      http://frrouting.org/yang/interface
 frr-vrf                  1.1      2019-12-06  I      http://frrouting.org/yang/vrf
 ietf-interfaces          1.1      2018-02-20         urn:ietf:params:xml:ns:yang:ietf-interfaces
 frr-route-map            1.1      2019-07-01  I      http://frrouting.org/yang/route-map
 frr-zebra                1.1      2019-06-01  I      http://frrouting.org/yang/zebra
 ...
 frr-routing              1.1      2019-08-15  I      http://frrouting.org/yang/routing
 ...
 Flags: I - Implemented, D - Deviated
 ...
 frr-routing              1.1      2019-08-15  I      http://frrouting.org/yang/routing
 frr-staticd              1.1      2019-12-03  I      http://frrouting.org/yang/staticd
 ...
 frr-bfdd                 1.1      2025-03-03  I      http://frrouting.org/yang/bfdd
```

The first table is `zebra`'s modules, the second `staticd`'s. `I` marks the modules each daemon implements; rows without it are imported only for their type definitions. A gNMI `CapabilityResponse` would carry the same facts: name, organization (here the namespace), and revision. There is no separate encodings list: `mgmtd` speaks JSON and XML.

In `frr-api` itself, notice three things:

- `remote` builds one `ssh r1 "vtysh -c '...' -c '...'"` line.
- `get` picks one of three `vtysh` commands by type.
- `set` stages every edit in a locked session first. It commits, in a second step, only if `vtysh` printed nothing. You will see why in Part 3.

Now read `eth2` three ways, or run **r1 eth2 operational state** from **Tests**:

```bash on:ctrl
frr-api get state '/frr-interface:lib/interface[name="eth2"]'
frr-api get config '/frr-interface:lib/interface[name="eth2"]'
frr-api get all '/frr-interface:lib/interface[name="eth2"]'
```
<!-- /only -->

```vendors
junos:
  cmd: show interfaces ge-0/0/1 terse
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-interfaces-terse.html
```

<!-- only: srl -->
Sample output from `capabilities` and `get`:
<!-- /only -->
<!-- only: frr -->
```text
{
  "frr-interface:lib": {
    "interface": [
      {
        "name": "eth2",
        "vrf": "default",
        "state": {
          "if-index": 23566,
          "mtu": 1500,
          "mtu6": 1500,
          "speed": 10000,
          "metric": 0,
          "phy-address": "aa:c1:ab:b1:f1:c1"
        },
        "frr-zebra:zebra": {
          "state": {
            "up-count": 3,
            "down-count": 3,
            "zif-type": "zif-veth"
          }
        }
      }
    ]
  }
}
```
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
```text
{
  "frr-interface:interface": [
    {
      "name": "eth2",
      "description": "to-r2",
      "frr-zebra:zebra": {
        "ipv4-addrs": [
          {
            "ip": "10.0.1.0",
            "prefix-length": 31
          }
        ]
      }
    }
  ]
}
```
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
The first reply (`state`) holds only `config false` leaves. The second (`config`) holds only what you configured. `get all` merges both into one tree, with `description` and `ipv4-addrs` sitting next to `state`. That is what gNMI's `ALL` returns.
<!-- /only -->

| Field | Meaning |
|---|---|
<!-- only: srl -->
| `source` | Target address (`192.168.1.1:57400`) that answered the RPC |
| `timestamp` / `time` | Nanosecond epoch and ISO-8601 time stamped by `r1`'s clock when the value was read |
| `updates[].Path` | Full YANG path including the `srl_nokia-interfaces:` module prefix (RFC 7951 §4) and list key `[name=ethernet-1/2]` |
| `updates[].values` | The typed value (`"up"`) decoded from the target's `state` datastore |
<!-- /only -->
<!-- only: frr -->
| top-level key | the module that owns the root of the reply (`frr-interface:lib`, or `frr-interface:interface` when you asked for a list entry) |
| `name` | the list key, the same `eth2` that was in your XPath |
| `state.*` | live values from the kernel, through `zebra` |
| `frr-zebra:zebra` | the augment `zebra` adds to every interface; its own `state` holds up/down counters |
<!-- /only -->

### What happened

<!-- only: srl -->
`gnmic capabilities` returned three things:
<!-- /only -->
<!-- only: frr -->
`frr-api capabilities` listed the modules each `mgmtd` back-end daemon implements, with their revisions. `get state` and `get config` read two different datastores: operational (served live by `zebra`) and running (held by `mgmtd`). The XPath `/frr-interface:lib/interface[name="eth2"]` is the same path you used in `auto-yang-frr`.
<!-- /only -->

<!-- only: srl -->
- `gNMI version: 0.10.0`;
- the supported encodings: the standard `JSON_IETF`, `PROTO` and `ASCII`, plus Nokia vendor-specific encoding IDs `42`–`50`, `52` and `53`;
- SR Linux's loaded `srl_nokia-*` and IETF YANG models.
<!-- /only -->
<!-- only: frr -->
Now the predict question. Ask for a `config false` leaf from the configuration view:
<!-- /only -->

<!-- only: srl -->
Notice that `/interface[name=ethernet-1/2]/oper-state` is the exact same YANG path you inspected in `auto-yang`.
<!-- /only -->
<!-- only: frr -->
```bash on:ctrl
frr-api get config '/frr-interface:lib/interface[name="eth2"]/state/mtu'
```
<!-- /only -->

<!-- only: srl -->
With `--type state`, `r1` returned `"up"` with a nanosecond timestamp from the router's clock. Request that exact `config false` path with `--type config`, and SR Linux returns `rpc error: code = InvalidArgument desc = Path not valid - unknown element 'oper-state'`. `oper-state` does not exist in the `running` configuration datastore. (Querying the enclosing `/interface[name=ethernet-1/2]` container with `--type config` succeeds, and leaves out all `config false` leaves.)
<!-- /only -->
<!-- only: frr -->
```text
(null)
```
<!-- /only -->

<!-- only: srl -->
In **Capture** on `ctrl–r1`, TCP port `57400` shows a TLS handshake followed by encrypted application data. Credentials and payloads never cross the wire in cleartext.
<!-- /only -->
<!-- only: frr -->
`mgmtd` answers `(null)`: there is nothing at that path in running. A gNMI server is stricter: SR Linux returns `InvalidArgument` for the same mistake. Both tell you the same thing, that state is not configuration, so check for both forms in your code. `get state` on the same path returns `"mtu": 1500`.
<!-- /only -->

<!-- only: srl -->
#### What `ctrl` printed
<!-- /only -->
<!-- only: frr -->
What none of these replies carry is a **timestamp**. A gNMI `Notification` says when `r1` read the value, by `r1`'s clock. With `frr-api` you only know when the reply arrived at `ctrl`. For counters (Part 2 of `auto-telemetry-frr`), that is the difference between a rate and a guess.
<!-- /only -->

<!-- only: srl -->
Captured in this lab, against `r1` at `192.168.1.1:57400`:
<!-- /only -->
<!-- only: frr -->
<details class="deeper"><summary>Going deeper: what SSH does on TCP 22, and how it compares with gNMI's TLS</summary>
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
**Capture** on `ctrl–r1` shows every `frr-api` call as one short SSH session. Its stages, from the
SSH protocol architecture (RFC 4251) and transport (RFC 4253):
<!-- /only -->

<!-- only: srl -->
The first line is the gNMI specification version the target implements. Each model line gives the
module's namespace and name, its organization and its revision date; `r1` listed 294 of them, almost
all `srl_nokia-*`. Of the encodings, `JSON_IETF`, `PROTO` and `ASCII` are names from the gNMI
specification's `Encoding` enum. The numbers are values outside that enum, which `gnmic` can only
print as numbers: Nokia's own encodings. Plain `JSON` and `BYTES` are absent, so a client asking for
them would be refused.
<!-- /only -->
<!-- only: frr -->
1. **Version exchange.** Each side sends a plain-text line such as `SSH-2.0-OpenSSH_<version>`.
   The algorithm lists of the key exchange that follows are readable too; everything after the
   key exchange is encrypted.
2. **Key exchange.** The two sides agree on algorithms and derive session keys (OpenSSH 10.0 and
   later use `mlkem768x25519-sha256`, a hybrid of a post-quantum algorithm and Curve25519, by
   default). `r1` proves its identity by signing with its **host key**; `ctrl`
   compares it with `~/.ssh/known_hosts`. A changed key stops the connection with a warning.
3. **User authentication** (RFC 4252). `ctrl` proves it holds the private key matching the line
   you put in `authorized_keys` by signing a value bound to this session. The private key never
   leaves `ctrl`, and passwords are off on `r1`.
4. **Channel.** `ctrl` opens a session channel and asks it to execute one command, the `vtysh -c
   …` line. Output comes back on the channel, then an exit status, then the connection closes.
<!-- /only -->

<!-- only: srl -->
#### The wrong data type, as `ctrl` printed it
<!-- /only -->
<!-- only: frr -->
TLS in gNMI does steps 2 and 3 with X.509 certificates instead of host keys and `authorized_keys`,
and then keeps the connection open for every later RPC. `frr-api` repeats all four steps per call,
which costs a few round trips and some central processing unit (CPU) time on each call; OpenSSH can keep one master connection open
and reuse it (`ControlMaster`), which is how real SSH-based tools such as Ansible soften this.
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
NETCONF uses SSH too, but differently: it asks for the `netconf` **subsystem** on port 830 (RFC
6242) instead of running a shell command. With NETCONF 1.1 each XML message is framed in chunks
that start with a length header (RFC 6242 §4.2), so a client never has to guess where an answer
ends; NETCONF 1.0 ended each message with the marker `]]>]]>` instead.
<!-- /only -->

</details>

<!-- only: srl -->
<details class="deeper"><summary>Going deeper: the GetRequest in bytes</summary>
<!-- /only -->
<!-- only: frr -->
> **Think about it:** SSH and TLS both encrypt. With `StrictHostKeyChecking accept-new`, `ctrl` trusted `r1`'s host key the first time it saw it. What attack is still possible on that very first connection, and how does gNMI with properly verified TLS certificates (not `--skip-verify`) close it?
<!-- /only -->

<!-- only: srl -->
Inside the TLS records, the request is small and fully structured: no path string is ever parsed on
the router. Each gRPC message travels behind a 5-byte prefix (gRPC over HTTP/2, "Length-Prefixed-Message"):
<!-- /only -->
<!-- only: frr -->
```quiz
question: "frr-api get config asks for eth2's state/mtu. What comes back?"
choices:
  - text: "(null), because there is nothing at that path in running"
    correct: true
    why: "mtu under state is config false; get state returns 1500."
  - text: "1500"
    why: "That's what get state returns."
  - text: "InvalidArgument"
    why: "That's how SR Linux's gNMI server answers; mgmtd returns (null). Code should handle both."
```
<!-- /only -->

<!-- only: srl -->
```figure
type: header
title: gRPC message prefix in front of the GetRequest
note: "Layout from the gRPC over HTTP/2 protocol document; 55 bytes is the minimal GetRequest below."
fields:
  - {name: Compressed-Flag, short: C, bits: 8, value: 0, about: "1 only if the message is compressed"}
  - {name: Message-Length, bits: 32, value: 55, highlight: true, about: "unsigned, big-endian"}
  - {name: Message, bytes: var, value: "GetRequest (protobuf)"}
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "What does a gNMI Notification carry that an frr-api reply doesn't?"
choices:
  - text: "A timestamp of when the router read the value, by its own clock"
    correct: true
    why: "Without it you only know arrival time, which turns rates into guesses."
  - text: "The YANG path"
    why: "Both identify the path."
  - text: "Encryption"
    why: "frr-api runs over SSH, which is encrypted too."
```
<!-- /only -->

<!-- only: srl -->
The message itself is Protocol Buffers. Every field starts with a **tag** byte, `(field number << 3) | wire type`;
wire type `2` (`LEN`) means "a length follows, then that many bytes" and is used for strings and nested
messages, and wire type `0` (`VARINT`) is a plain number (Protocol Buffers encoding guide). With the
field numbers from `gnmi.proto`, the smallest GetRequest for the path you queried, `type: STATE` and
`encoding: JSON_IETF`, is these 55 bytes:
<!-- /only -->
<!-- only: frr -->
## Part 2 — Merge versus replace
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
### Why merging leaves stale configuration behind
<!-- /only -->

<!-- only: srl -->
Three things follow from this layout. A key is a map, so the router gets `name` and `ethernet-1/2` as
separate strings and never has to split `[name=ethernet-1/2]` itself. `CONFIG`, `STATE` and
`OPERATIONAL` are the numbers `1`, `2` and `3`, and `ALL` is `0`, which Protocol Buffers doesn't send
at all, so a request without a type asks for everything. And `JSON_IETF` is just the number `4`
(`JSON` is `0`, `PROTO` `2`, `ASCII` `3`), which is all `Capabilities` lists under supported encodings.
A real client may add fields such as a `prefix` or an `origin`; this is the minimum the specification needs.
<!-- /only -->
<!-- only: frr -->
Suppose `r1`'s loopback `lo0` is supposed to have only `10.255.10.1/32`, but an engineer added `10.255.99.1/32` during a test and forgot to remove it. Check `lo0` from `ctrl` right now, or run **r1 lo0 configured addresses** from **Tests**:

```bash on:ctrl
frr-api get config '/frr-interface:lib/interface[name="lo0"]'
```

```text
{
  "frr-interface:interface": [
    {
      "name": "lo0",
      "description": "lo0-intent",
      "frr-zebra:zebra": {
        "ipv4-addrs": [
          {
            "ip": "10.255.10.1",
            "prefix-length": 32
          },
          {
            "ip": "10.255.99.1",
            "prefix-length": 32
          }
        ]
      }
    }
  ]
}
```

Both addresses are in the `ipv4-addrs` list. Suppose your automation sends a `merge` containing `10.255.10.1`. The merge adds it to the list (where it already is), and `10.255.99.1` stays alive forever. A `replace` on the `frr-zebra:zebra` container declares the complete desired subtree.

```show
title: Merge keeps stale state; replace enforces exact intent
text: "Simulated. lo0 starts with two IPv4 addresses. Merge keeps the stale one; replace removes it."
tables:
  "r1: lo0 ipv4-addrs":
    columns: [prefix, status]
    rows:
      - [10.255.10.1/32, desired]
      - [10.255.99.1/32, stale]
simulate:
  - caption: "What-if: ctrl merges frr-zebra:zebra with only 10.255.10.1/32. Merge adds, so 10.255.99.1/32 survives."
    send:
      - {from: ctrl, to: r1, label: "merge 10.255.10.1/32", color: "#e8590c"}
    ports: {r1:eth1: {text: "stale IP remains", tone: warn}}
  - caption: "Task 2: ctrl replaces frr-zebra:zebra with only 10.255.10.1/32."
    send:
      - {from: ctrl, to: r1, label: "replace zebra", color: "#2b8a3e"}
    ports: {r1:eth1: {text: "exact intent", tone: ok}}
    tables:
      "r1: lo0 ipv4-addrs":
        del: [10.255.99.1/32]
```

### What if you send a merge instead of a replace?

Run the `merge` first and see for yourself that `10.255.99.1` does not disappear:

```bash on:ctrl
frr-api set merge '/frr-interface:lib/interface[name="lo0"]/frr-zebra:zebra' \
  '{"frr-zebra:zebra": {"ipv4-addrs": [{"ip": "10.255.10.1", "prefix-length": 32}], "enabled": true}}'
frr-api get config '/frr-interface:lib/interface[name="lo0"]'
```

```text
OK: committed (or nothing to change)
{
  "frr-interface:interface": [
    {
      "name": "lo0",
      "description": "lo0-intent",
      "frr-zebra:zebra": {
        "ipv4-addrs": [
          {
            "ip": "10.255.10.1",
            "prefix-length": 32
          },
          {
            "ip": "10.255.99.1",
            "prefix-length": 32
          }
        ],
        "enabled": true
      }
    }
  ]
}
```

The merge did commit something: `"enabled": true` is new. On `r1`, `show mgmt commit-history` gains a line. But the stale address is still there.

**Predict:** Now send the exact same JSON with `replace` instead of `merge`. `lo0`'s `description` is not in the payload. Will it survive the replace? Why or why not?

**Task 2.** From `ctrl`, replace `lo0`'s `frr-zebra:zebra` container on `r1` with only `10.255.10.1/32` (and `"enabled": true`), removing `10.255.99.1/32`.

```bash on:ctrl
frr-api set replace '/frr-interface:lib/interface[name="lo0"]/frr-zebra:zebra' \
  '{"frr-zebra:zebra": {"ipv4-addrs": [{"ip": "10.255.10.1", "prefix-length": 32}], "enabled": true}}'
frr-api get config '/frr-interface:lib/interface[name="lo0"]'
```

```vendors
junos:
  cmd: show interfaces lo0 terse
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-interfaces-terse.html
```

```text
{
  "frr-interface:interface": [
    {
      "name": "lo0",
      "description": "lo0-intent",
      "frr-zebra:zebra": {
        "ipv4-addrs": [
          {
            "ip": "10.255.10.1",
            "prefix-length": 32
          }
        ],
        "enabled": true
      }
    }
  ]
}
```

And in `r1`'s kernel:

```bash on:r1
ip -br addr show lo0
```

```text
lo0              UNKNOWN        10.255.10.1/32 fe80::78dd:f5ff:fe24:4e14/64
```

### What happened

The `merge` added to the list and left `10.255.99.1` untouched. Switching to `replace` told `r1` to make `lo0`'s `frr-zebra:zebra` container match the payload **exactly**. So `zebra` deleted `10.255.99.1/32` from the interface and kept `10.255.10.1/32`, in one commit. `description: lo0-intent` survived because it lives in `frr-interface`, outside the replaced container. (`UNKNOWN` is normal for a Linux dummy interface: it has no carrier to report.)

This is why declarative automation prefers `replace` at the right scope: an interface's address container, a prefix list, a route map. The controller doesn't need to find out what an operator might have left behind before it enforces the desired state.

> **Think about it:** What happens if you run the same `replace` and forget `"enabled": true` in the JSON? (It does happen: the leaf vanishes from running, because `replace` deletes everything in the container you didn't send.)

```quiz
question: "After a replace of lo0's frr-zebra:zebra container, why did description lo0-intent survive?"
choices:
  - text: "It lives in frr-interface, outside the replaced container"
    correct: true
    why: "Replace only affects the subtree you name; scope decides what disappears."
  - text: "Descriptions are never removed by replace"
    why: "A replace at the interface level would remove it."
  - text: "mgmtd restored it from the commit history"
    why: "It was never touched."
```

```quiz
question: "lo0 has 10.255.99.1/32 and you merge 10.255.10.1/32. What does lo0 hold?"
choices:
  - text: "Both addresses"
    correct: true
    why: "Merge adds and leaves everything else alone."
  - text: "Only 10.255.10.1/32"
    why: "That's what replace does."
  - text: "Only 10.255.99.1/32"
    why: "The merge added the new address."
```

## Part 3 — Multi-path atomic set and idempotence

### One transaction across two daemons

Real network changes rarely touch a single leaf. Bringing up a new loopback `lo1` and routing towards `r2`'s loopback touches **two** parts of the YANG tree, owned by **two** daemons: `/frr-interface:lib/interface[name="lo1"]` (`zebra`) and `/frr-routing:routing` (`staticd`). If a script sent those as two separate requests and crashed in between, the router would be half-changed.

Why are there two daemons at all? FRR is built as a suite of daemons: each major protocol runs in its own process and talks to zebra, which coordinates routing decisions and talks to the data plane. FRR's documentation gives the reason: an error, crash or exploit in one protocol daemon will generally not affect the others ([FRR, About](https://docs.frrouting.org/en/latest/about.html)). The price of that isolation is that one change can span several processes, so something has to coordinate them. In FRR that coordinator is the management daemon, which its documentation says brings better control over configuration validation, commit and rollback ([FRR, MGMTd](https://docs.frrouting.org/en/latest/mgmtd.html)).

`frr-api set` takes several edits and turns them into one transaction. It stages each `mgmt edit` in a locked session. Only if every edit was accepted does it run `mgmt commit apply`. `mgmtd` then hands each daemon its part, together.

That two-step design is there for a reason you can see in the code. `vtysh -c` *carries on* after a refused command. So putting `mgmt commit apply` at the end of the same command line would commit the edits that were accepted, and silently drop the one that wasn't. A gNMI server does this check inside one RPC; a client of a CLI has to do it itself.

Every path is also keyed (`[name="lo1"]`, the address `ip` + `prefix-length`, the route's `prefix`). So sending the same request again is **idempotent**.

```show
title: One atomic set creates lo1 and its route, idempotently
text: "Simulated. ctrl bundles two YANG paths in one request; re-running it changes nothing."
tables:
  "r1: state":
    columns: [branch, value]
    rows:
      - ["/frr-interface:lib/interface[lo1]", "(absent)"]
      - ["/frr-routing:routing static", "(none)"]
simulate:
  - caption: "ctrl stages two merges: lo1 (zebra) and a static route to 10.255.0.2/32 (staticd)."
    send:
      - {from: ctrl, to: r1, label: "stage lo1 + route", color: "#1c7ed6"}
    ports: {r1:eth1: {text: "staged", tone: warn}}
  - caption: "Both edits were accepted, so ctrl commits. mgmtd applies both daemons' parts in one transaction."
    send:
      - {from: ctrl, to: r1, label: "commit apply", color: "#2b8a3e"}
    ports: {r1:eth1: {text: "lo1 up", tone: ok}}
    tables:
      "r1: state":
        set:
          - ["/frr-interface:lib/interface[lo1]", "10.255.20.1/32 (api-managed)"]
          - ["/frr-routing:routing static", "10.255.0.2/32 via 10.0.1.1"]
  - caption: "Idempotence check: ctrl sends the same request again. OK, and no new commit."
    send:
      - {from: ctrl, to: r1, label: "set (repeat)", color: "#1c7ed6"}
      - {from: r1, to: ctrl, label: "OK, nothing to change", color: "#2b8a3e", at: 0.7}
```

**Predict:** This set uses `merge`, not `replace`. Suppose someone added a second address to `lo1` between your two runs. Would the second run remove it? Why or why not?

**Task 3.** From `ctrl`, send a single `frr-api set` that creates `lo1` (description `api-managed`, IPv4 `10.255.20.1/32`, `enabled`) and adds a static route to `10.255.0.2/32` via `10.0.1.1`. Then run the exact same command a second time to confirm idempotence.

Write the two pieces of intent as files first. The route's JSON is long because the one-line `ip route` command really is this deep a tree (you saw it staged in `auto-yang-frr`):

```bash on:ctrl
cat > /root/intent/lo1.json <<'JSON'
{"frr-interface:interface": [{"name": "lo1", "description": "api-managed",
  "frr-zebra:zebra": {"ipv4-addrs": [{"ip": "10.255.20.1", "prefix-length": 32}], "enabled": true}}]}
JSON
cat > /root/intent/route.json <<'JSON'
{"frr-routing:routing": {"control-plane-protocols": {"control-plane-protocol": [
  {"type": "frr-staticd:staticd", "name": "staticd", "vrf": "default",
   "frr-staticd:staticd": {"route-list": [
     {"prefix": "10.255.0.2/32", "src-prefix": "::/0", "afi-safi": "frr-routing:ipv4-unicast",
      "path-list": [{"table-id": 0, "distance": 1, "frr-nexthops": {"nexthop": [
        {"nh-type": "ip4", "vrf": "default", "gateway": "10.0.1.1", "interface": "(null)"}]}}]}]}}]}}}
JSON
frr-api set merge '/frr-interface:lib/interface[name="lo1"]' @/root/intent/lo1.json \
            merge '/frr-routing:routing' @/root/intent/route.json
```

```text
OK: committed (or nothing to change)
```

The `nexthop` list is keyed by `nh-type`, `vrf`, `gateway` *and* `interface`. So even a next hop with no interface needs a value there: FRR stores the literal `"(null)"`, which you saw in the candidate in `auto-yang-frr`. Run the same `frr-api set` line again, then check on `r1`:

```on:r1
show mgmt commit-history
show ip route 10.255.0.2/32
show interface lo1 json
```

```vendors
junos:
  cmd: show interfaces lo0 terse
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-interfaces-terse.html
```

```text
Last 10 commit history:
Slot Commit-ID               Commit-Record-Time
   0 20261201194927800257019 2026-12-01T19:49:27,800257019
   1 20261201194918540242347 2026-12-01T19:49:18,540242347
   2 20261201194917346487930 2026-12-01T19:49:17,346487930
   3 20261201194851745011916 2026-12-01T19:48:51,745011916
Routing entry for 10.255.0.2/32
  Known via "static", distance 1, metric 0, best
  Last update 00:00:01 ago
  * 10.0.1.1, via eth2, weight 1

{
  "lo1":{
    "administrativeStatus":"up",
    "operationalStatus":"up",
    ...
    "description":"api-managed",
```

### What happened

Both edits were staged and committed in a single transaction: slot 0 in the history is the whole of Task 3, interface and route together. (Slot 1 is your Task 2 replace, slot 2 the what-if merge, slot 3 `r1`'s startup configuration.) The second run printed the same `OK`, but the history did **not** grow: `mgmtd` compared the new candidate with running, found nothing to change, and recorded no commit. No duplicates, no interface flap.

A `merge` only adds, though. It would not have removed an extra address that someone added in between; only a `replace` at the right scope does that (Part 2).

### What if one edit in the set is bad?

Send a set whose first edit is fine and whose second has an impossible prefix length:

```bash on:ctrl
frr-api set merge '/frr-interface:lib/interface[name="lo2"]' \
  '{"frr-interface:interface": [{"name": "lo2", "description": "half-done"}]}' \
  merge '/frr-routing:routing' \
  '{"frr-routing:routing": {"control-plane-protocols": {"control-plane-protocol": [{"type": "frr-staticd:staticd", "name": "staticd", "vrf": "default", "frr-staticd:staticd": {"route-list": [{"prefix": "10.255.0.9/33", "src-prefix": "::/0", "afi-safi": "frr-routing:ipv4-unicast"}]}}]}}}'
frr-api get config '/frr-interface:lib/interface[name="lo2"]'
```

```text
% YANG error(s):
 Path: Data location "/frr-routing:routing/control-plane-protocols/control-plane-protocol[type='frr-staticd:staticd'][name='staticd'][vrf='default']/frr-staticd:staticd/route-list/prefix", line number 1.
 Error: Invalid union value "10.255.0.9/33" - no matching subtype found:
    libyang 2 - ipv4-prefix, version 1: Unsatisfied pattern - "10.255.0.9/33" does not conform to "(([0-9]|[1-9][0-9]|1[0-9][0-9]|2[0-4][0-9]|25[0-5])\.){3}([0-9]|[1-9][0-9]|1[0-9][0-9]|2[0-4][0-9]|25[0-5])/(([0-9])|([1-2][0-9])|(3[0-2]))".
    libyang 2 - ipv6-prefix, version 1: Unsatisfied pattern - "10.255.0.9/33" ...

 (for MESSAGE_EDIT_REQ, client vty-mgmtd-52)
FAILED: candidate aborted, nothing committed
(null)
```

`prefix` is a YANG *union* of IPv4 and IPv6 prefix types. So `libyang`, the YANG library inside `mgmtd`, tries both and explains why each failed. `frr-api` saw the error after staging and ran `mgmt commit abort`, so `lo2`'s valid description never reached running. That is the all-or-nothing behavior of a gNMI `Set`, rebuilt from a CLI and a careful client.

That combination (one transaction across paths, `replace` for drift-free subtrees, and idempotence) is what makes unattended network automation safe to retry.

<details class="deeper"><summary>Going deeper: gNMI vs NETCONF and RESTCONF, and FRR's own gRPC</summary>

Three model-driven protocols share the same YANG models:

- **NETCONF** (RFC 6241): runs over SSH (port 830) using XML; supports explicit candidate locking, `validate`, `confirmed-commit`, and rollback. `mgmtd`'s `merge`/`replace`/`create`/`delete`/`remove` verbs come from its `edit-config` operation.
- **RESTCONF** (RFC 8040): maps YANG paths onto standard HTTP or HTTP Secure (HTTPS) verbs (`GET`, `PUT`, `PATCH`, `DELETE`) with JSON or XML.
- **gNMI**: runs over gRPC and HTTP/2 with Protocol Buffers and `JSON_IETF`; unifies configuration (`Get`/`Set`) and streaming telemetry (`Subscribe`) in one protocol.

FRR's developer documentation describes `mgmtd` as the place where front ends like these are meant to plug in; today its front ends are `vtysh` and a local Unix socket. FRR can also be built with a gRPC module of its own (an FRR-specific API, not gNMI), but this lab's FRR image is not built with it.
<!-- /only -->

</details>

<!-- only: srl -->
> **Think about it:** Why does `gnmic` distinguish `--skip-verify` (TLS enabled, server certificate not checked against a CA) from `--insecure` (no TLS at all)? Which one leaks the router password on the wire?
<!-- /only -->
<!-- only: frr -->
```quiz
question: "You run the same frr-api set twice. Does the commit history grow on the second run?"
choices:
  - text: "No; mgmtd finds nothing to change and records no commit"
    correct: true
    why: "Idempotent: same desired state, no new transaction."
  - text: "Yes, by one identical commit"
    why: "mgmtd compares candidate with running first and skips empty commits."
  - text: "Yes, and lo1 gets a second address"
    why: "Keyed list entries can't duplicate."
```
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
```quiz
question: "One edit in a two-edit set has a /33 prefix. What happens to lo2's valid description?"
choices:
  - text: "It never reaches running; frr-api aborts the candidate"
    correct: true
    why: "All or nothing, as a gNMI Set would behave."
  - text: "It is committed, and only the route fails"
    why: "That would be a half-change; the client aborts the whole set."
  - text: "It stays staged for the next set"
    why: "The abort clears the candidate."
```
<!-- /only -->

## Implementation notes

<!-- only: srl -->
- **SR Linux gNMI server per network-instance.** SR Linux separates management services by `network-instance`: containerlab enables `grpc-server mgmt` on `mgmt` by default, so reaching gNMI over a routed data interface (`e1-1` in `default`) requires adding a `grpc-server` bound to `network-instance default`.
- **SR Linux 25.10 gNMI version and encodings.** SR Linux 25.10 advertises gNMI `0.10.0` and standard encodings `JSON_IETF`, `PROTO`, and `ASCII` (plus Nokia vendor-specific encoding IDs `42`–`50`, `52` and `53`). Plain `JSON` and `BYTES` are not advertised.
- **SR Linux `JSON_IETF` keys.** When sending native SR Linux paths without an OpenConfig prefix, SR Linux accepts unprefixed `JSON_IETF` keys inside the target subtree (`{"admin-state":"enable", ...}`), while strictly enforcing RFC 7951 types (strings for 64-bit counters, booleans for flags, arrays for YANG lists).
- **Replace scope.** Replacing a container (`/ipv4`) is portable across gNMI implementations; replacing a bare list path without a key behaves differently across vendors, so prefer targeting the enclosing container or keyed list entry.
<!-- /only -->
<!-- only: frr -->
- **No gNMI in FRR.** FRR 10.4 has no gNMI server, and the lab doesn't pretend: no gRPC, no `gnmic`, no TLS. `frr-api` maps the gNMI operations onto `mgmtd` over SSH; the mapping table in Concepts shows the equivalent gNMI call for each step.
- **`frr-api` is a teaching client.** It opens one SSH connection per request, cannot stream, and puts JSON on a command line (it compacts it with `jq -c`, so the CLI sees one token). Real controllers use a library and a proper protocol.
- **`vtysh -c` does not stop on errors.** It runs every `-c` command even after one is refused, and still exits `0`. That's why `frr-api set` commits in a separate step, and why scripts that drive `vtysh` must check its output, not its exit code.
- **Idempotence is visible.** `mgmtd` records a commit only when running actually changes, so a repeated request leaves `show mgmt commit-history` as it was.
- **What `mgmtd` covers.** In FRR 10.4, `mgmtd` manages `zebra` (interfaces, addresses) and `staticd` (static routes). Border Gateway Protocol (BGP) and Open Shortest Path First (OSPF) configuration is not in its datastores yet, so `frr-api` can't set it.
<!-- /only -->

## Summary

<!-- only: srl -->
- You opened the gNMI server on a router to an automation host, then discovered its models and read
  configuration and state as structured data.
- gNMI gives a program four typed operations: Capabilities, Get, Set and Subscribe. They run over
  gRPC on one encrypted connection.
- A read names its view. Asking for a state value from the configuration view returned an error,
  because that value does not exist in running.
- An update merged into the address list and left the stale address in place. A replace of the same
<!-- /only -->
<!-- only: frr -->
- You opened the management path on a router to an automation host, then discovered its models and
  read configuration and state as structured data. The lab used SSH, because FRR has no gNMI server.
- gNMI gives a program four typed operations: Capabilities, Get, Set and Subscribe. This lab's small
  client maps the first three onto FRR's own commands.
- A read names its view. Asking for a state value from the configuration view returned nothing on
  FRR, where a gNMI server would return an error.
- A merge added to the address list and left the stale address in place. A replace of the same
<!-- /only -->
  container removed it.
- A replace changes only what is under the path it names, so the scope you choose decides what it
  can delete.
<!-- only: srl -->
- You created a loopback and bound it to its network instance, two branches of the tree, as one
  transaction. If any operation breaks the schema, the whole request is rolled back.
- Sending the same request again left the router in the same state, with no duplicates. That makes a
  retry safe.
<!-- /only -->
<!-- only: frr -->
- You sent an interface and a static route, owned by two daemons, as one transaction. A set with one
  bad edit changed nothing.
- Sending the same request again left the router in the same state, and FRR recorded no new commit.
  That makes a retry safe.
<!-- /only -->

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
<!-- only: srl -->
| gNMI | A dedicated API for programs, built on gRPC | gNMI over gRPC: why not SSH and CLI? |
| Target | The router that answers gNMI requests | Capabilities, Get, and JSON_IETF encoding |
| gRPC | A remote procedure call framework that carries binary messages over HTTP/2 | gNMI over gRPC: why not SSH and CLI? |
<!-- /only -->
<!-- only: frr -->
| gNMI | A dedicated API for programs, built on gRPC, that this lab imitates over SSH | What gNMI is, and what stands in for it here |
| Host key | The key a router proves its identity with; the client records it on first contact | What gNMI is, and what stands in for it here |
| gRPC | A remote procedure call framework that carries binary messages over HTTP/2 | What gNMI is, and what stands in for it here |
<!-- /only -->
| Capabilities | Asks which gNMI version, models and encodings the target supports | Capabilities, Get, and JSON_IETF encoding |
| Get | Reads one or more paths from a chosen view: configuration, state or both | Capabilities, Get, and JSON_IETF encoding |
| JSON_IETF | The JSON encoding of YANG data that RFC 7951 defines | Capabilities, Get, and JSON_IETF encoding |
| Set | Changes configuration in a single atomic transaction | Capabilities, Get, and JSON_IETF encoding |
<!-- only: srl -->
| Update | Merges your values into the existing tree and leaves the rest | Atomic Set: delete, replace, update, and idempotence |
<!-- /only -->
<!-- only: frr -->
| Merge | FRR's name for gNMI's update: adds or changes what you send and leaves the rest | Atomic Set: delete, replace, update, and idempotence |
<!-- /only -->
| Replace | Makes a subtree match the payload exactly, deleting what is missing from it | Atomic Set: delete, replace, update, and idempotence |
| Idempotence | Applying the same request once or ten times leaves the router in the same state | Atomic Set: delete, replace, update, and idempotence |
<!-- only: srl -->
| Replace scope | How high in the tree the path points, which decides what a replace can delete | Part 2 — Atomic Set: update versus replace |
<!-- /only -->
<!-- only: frr -->
| Replace scope | How high in the tree the path points, which decides what a replace can delete | Part 2 — Merge versus replace |
<!-- /only -->

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check auto-gnmi
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check auto-gnmi-frr
```
<!-- /only -->

## Further consideration

<!-- only: srl -->
1. A `SetRequest` contains a `--delete` for an old static route, a `--replace` for a prefix list, and an `--update` for a neighbor description. In what order does the gNMI server execute them, and why does the specification fix that order?
2. Replacing `/interface[name=ethernet-1/2]` when you only meant to replace `/interface[name=ethernet-1/2]/subinterface[index=0]/ipv4` can wipe out the interface's description, Maximum Transmission Unit (MTU), and other subinterfaces. How do you choose the right replace boundary?
3. Why is `--skip-verify` acceptable in a local lab but dangerous in production? What attack does proper TLS certificate verification prevent?
4. Compare pushing a 50-router change with `gnmic set` (atomic per router) against a human pasting CLI commands over SSH. What failure modes does gNMI eliminate, and what failure modes remain across *multiple* routers?
<!-- /only -->
<!-- only: frr -->
1. A gNMI `SetRequest` contains a `delete` for an old static route, a `replace` for a prefix list, and an `update` for a description. In what order does the gNMI server execute them, and why does the specification fix that order? In what order would `frr-api` stage them?
2. Replacing `/frr-interface:lib/interface[name="eth2"]` when you only meant to replace its `frr-zebra:zebra` container would wipe out the interface's description too. How do you choose the right replace boundary?
3. `frr-api` stages, then commits in a second SSH session. What could another operator do between those two steps, and what would end up in the commit? How does a single gNMI `Set` (or `mgmt edit ... lock commit`) avoid that window?
4. Compare pushing a 50-router change with `frr-api set` (atomic per router) against a human pasting CLI commands over SSH. What failure modes does the transaction eliminate, and what failure modes remain across *multiple* routers?
<!-- /only -->

## Reference

<!-- only: srl -->
- [OpenConfig gNMI Specification §2.2.2, §2.3, §2.5, §3.1–§3.4](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md): `PathElem` wire encoding, `Capabilities`, `Get`, `Set`, operation ordering (`delete` → `replace` → `update`), the `Encoding` enum, and atomicity (Concepts, Parts 1–3).
<!-- /only -->
<!-- only: frr -->
- [OpenConfig gNMI Specification §2.2.2, §3.2–§3.4](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md): `PathElem` wire encoding, `Capabilities`, `Get`, `Set`, operation ordering (`delete` → `replace` → `update`), and atomicity (Concepts, Parts 1–3).
- [OpenSSH release notes](https://www.openssh.org/releasenotes.html): OpenSSH 10.0 uses `mlkem768x25519-sha256` by default for key agreement (Going deeper).
<!-- /only -->
- [RFC 7951](https://www.rfc-editor.org/rfc/rfc7951.html): JSON Encoding of Data Modeled with YANG (`JSON_IETF`) (Concepts, Parts 1–2).
<!-- only: srl -->
- [OpenConfig home page](https://www.openconfig.net/): an open source project led by an Operator Working Group, with contributions from operators, equipment vendors and the wider community (Introduction; Concepts: why not SSH and CLI).
- [OpenConfig gNMI Specification, front matter](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md): contributors list; version 0.10.0, dated May 25, 2023 (Introduction).
- [About gRPC](https://grpc.io/about/), "The story behind gRPC": Stubby, used for over a decade; the March 2015 decision to build its next version as open source (Going deeper: where gRPC came from).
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
<!-- /only -->
<!-- only: frr -->
- [RFC 4251](https://www.rfc-editor.org/rfc/rfc4251.html), [RFC 4252](https://www.rfc-editor.org/rfc/rfc4252.html), [RFC 4253](https://www.rfc-editor.org/rfc/rfc4253.html): SSH architecture, user authentication and transport, including the RFC 4253 version string (§4.2) and the unencrypted KEXINIT algorithm lists (§7.1) (Part 1, Going deeper).
- [RFC 6242](https://www.rfc-editor.org/rfc/rfc6242.html): NETCONF over SSH (Part 1, Going deeper).
- [RFC 6241 §7.2](https://www.rfc-editor.org/rfc/rfc6241.html#section-7.2): NETCONF `edit-config` operations `merge`, `replace`, `create`, `delete`, `remove` (Concepts, Part 2).
- [FRR MGMTd (Management Daemon)](https://docs.frrouting.org/en/latest/mgmtd.html): `mgmt edit`, `mgmt commit`, `show mgmt get-data`, `show mgmt datastore-contents` (Parts 1–3).
- [FRR MGMTD Development](https://docs.frrouting.org/projects/dev-guide/en/latest/mgmtd-dev.html): `mgmtd`'s front-end and back-end design (Going deeper).
- [Ylönen, "SSH - Secure Login Connections over the Internet"](https://www.usenix.org/legacy/publications/library/proceedings/sec96/full_papers/ylonen/ylonen.ps): SSH first published July 1995; intended as a replacement for rsh, rlogin, rcp, rdist and telnet (Concepts: what gNMI is).
- T. Ylonen and C. Lonvick, editor, ["RFC 4251: The Secure Shell (SSH) Protocol Architecture"](https://www.rfc-editor.org/rfc/rfc4251.html), January 2006 (Concepts: what gNMI is).
- [OpenConfig home page](https://www.openconfig.net/): an open source project led by an Operator Working Group; [OpenConfig gNMI Specification, front matter](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md): contributors list (Introduction; Concepts: what gNMI is).
- [FRR, About](https://docs.frrouting.org/en/latest/about.html): a suite of daemons, each major protocol in its own daemon talking to zebra; an error, crash or exploit in one generally not affecting the others; [FRR, MGMTd](https://docs.frrouting.org/en/latest/mgmtd.html), introduction: better control over configuration validation, commit and rollback (Part 3: one transaction across two daemons).
<!-- /only -->
