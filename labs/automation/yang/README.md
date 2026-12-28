# YANG: the model behind the CLI

## Before you start

- `auto-primer`: the plain-English overview of data models, datastores, and transactions.
- `auto-reading-yang-datastores`: deeper dive into Yet Another Next Generation (YANG) 1.1 schema building blocks, validation constraints, and the Network Management Datastore Architecture (NMDA).
- `bgp-ebgp-fundamentals`: basic comfort with the SR Linux Command-Line Interface (CLI) and candidate mode.

## Scenario

Two edge routers, `r1` and `r2`, are connected by two point-to-point links. The primary link on `e1-1` (`10.0.1.0/31`) is already up and carrying traffic. A second backup link on `e1-2` (`10.0.2.0/31`) is cabled and configured on `r2`, but `r1` has `e1-2` administratively disabled with no address.

Both routers run Nokia SR Linux. SR Linux is built model-first: every setting lives in YANG schemas, with separate candidate, running and state datastores. It also has a built-in gRPC Network Management Interface (gNMI) server, used in the next labs. FRRouting (FRR) has modeled part of its configuration in YANG since version 9, through its `mgmtd` daemon, but it has no gNMI server; `auto-yang-frr` teaches that version.

In this lab you inspect the YANG tree behind SR Linux's CLI. You separate configured intent from live operational state on the backup link. You watch schema validation reject a broken reference before it touches the running router. Finally, you bring up a new loopback in a single atomic transaction.

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| `r1` | Autonomous System (AS) 65001 edge (SR Linux) | `system0` `10.255.0.1/32`; `lo0` `10.255.10.1/32` (Task 3) | `e1-1` `10.0.1.0/31` → `r2`; `e1-2` `10.0.2.0/31` → `r2` (disabled at start) |
| `r2` | AS 65002 edge (SR Linux) | `system0` `10.255.0.2/32` | `e1-1` `10.0.1.1/31` → `r1`; `e1-2` `10.0.2.1/31` → `r1` |

## Concepts for this lab

### Why screen-scraping breaks

For decades, network scripts logged in over Secure Shell (SSH), typed a `show` command, and parsed the text meant for human eyes. That approach, called **screen-scraping**, breaks silently. A software release widens a column, renames a heading, or wraps a long interface name onto a second line, and the parser reads garbage. Worse, pushing configuration a line at a time over a CLI leaves the router half-configured if line 12 of 20 fails with a syntax error.

A **data model** solves both problems by giving every setting and every live counter a fixed name, a fixed data type, and a fixed place in a tree. Programs read and write structured data such as JavaScript Object Notation (JSON) instead of guessing where a text column starts. For the full background on YANG and datastores, see `auto-reading-yang-datastores`.

Operators asked for exactly this a long time ago. At a 2002 Internet Architecture Board workshop, reported in Request for Comments (RFC) 3535, they called using a CLI as a programmatic interface troublesome, because its output has to be parsed, and they asked for configuration to be kept clearly apart from operational state ([RFC 3535 §2.4, §3](https://www.rfc-editor.org/rfc/rfc3535.html)). The standards that followed were the Network Configuration Protocol (NETCONF) and then YANG, first published as RFC 6020, which says YANG's C-like syntax "was chosen specifically for its readability": the time of people who read models was valued above that of the people who write them ([RFC 6020 §6](https://www.rfc-editor.org/rfc/rfc6020.html#section-6)). So the module text in the fold below looks like a C program, with braces and semicolons.

### YANG 1.1: containers, lists, keys, leaves, and constraints

YANG 1.1 is the schema language routers use to describe that tree. Request for Comments (RFC) 7950 defines it. A schema is split into **modules**, such as `srl_nokia-interfaces`, and each module owns a unique **namespace**. Every node inside a module is one of five building blocks:

- **Container** (RFC 7950 §7.5): a branch that groups related items and holds no value of its own, such as `ipv4` or `statistics`.
- **List** (RFC 7950 §7.8): a repeating table of entries, such as `interface` or `address`. Every configuration list requires a **key** (RFC 7950 §7.8.2): one or more leaves that uniquely name each entry, such as `name` (`ethernet-1/1`) or `ip-prefix` (`10.0.1.0/31`).
- **Leaf** (RFC 7950 §7.6): a single typed value at the tip of a branch, such as `admin-state` (enumeration `enable` or `disable`), `mtu` (integer in range), or `oper-state` (`up` or `down`).
- **Leaf-list** (RFC 7950 §7.7): an array of simple typed values with no child containers, such as `phy-group-members`.
- **Config flag** (RFC 7950 §7.21.1): every node is marked `config true` (you can write it) or `config false` (read-only operational state populated by the router). Any child under a `config false` container is automatically read-only.

Every value in the tree has an unambiguous **path** from the root. Brackets pick each list entry by its key. For example, `r1`'s primary Internet Protocol (IP) version 4 (IPv4) address lives at `/interface[name=ethernet-1/1]/subinterface[index=0]/ipv4/address[ip-prefix=10.0.1.0/31]`.

RFC 7951 (*JSON Encoding of Data Modeled with YANG*) says exactly how that tree is written as JSON. Each container becomes a JSON object (`"ipv4": { ... }`). Each list becomes a JSON array of objects, even when it holds a single entry (`"address": [ { "ip-prefix": "10.0.1.0/31" } ]`). Each leaf becomes a key-value pair, typed by the schema.

One RFC 7951 rule catches almost every newcomer off guard. 64-bit integers (`int64` and `uint64`, used for packet and byte counters) and `decimal64` values are written as **JSON strings**, such as `"in-packets": "6"` (RFC 7951 §6.1). The reason: standard JavaScript parsers store JSON numbers as Institute of Electrical and Electronics Engineers (IEEE) 754 double-precision floats. Those lose exact integer precision above $2^{53} - 1$. Quoting 64-bit counters keeps every digit intact, whatever language reads them.

<details class="deeper"><summary>Going deeper: from YANG text to JSON, rule by rule</summary>

A YANG module is plain text. A list of addresses keyed by prefix, written the way RFC 7950 §7.8
shows lists, looks like this (a simplified sketch for teaching, not SR Linux's own module text):

```text
list address {
  key "ip-prefix";
  leaf ip-prefix { type string; }
  leaf primary   { type empty; }
}
```

RFC 7951 then fixes how each piece of an instance is written in JSON, type by type (the leaf names
in the examples are illustrations, not all from this lab's models):

| YANG | JSON | Example | RFC 7951 |
|---|---|---|---|
| `list` | an array of objects, even with one entry | `"address": [ {"ip-prefix": "10.0.1.0/31"} ]` | §5.4 |
| `uint32` and smaller integers | a JSON number | `"index": 0` | §6.1 |
| `int64`, `uint64`, `decimal64` | a JSON *string* | `"in-packets": "6"` | §6.1 |
| `enumeration` | a string holding the enum's name | `"admin-state": "enable"` | §6.4 |
| `boolean` | the literal `true` or `false` | `"enabled": true` | §6.3 |
| `empty` (a flag with no value) | `[null]`, an array holding one null | `"primary": [null]` | §6.9 |

The odd `[null]` exists because many languages treat a member whose value is `null` as absent; an
array with one null survives the round trip (RFC 7951 §6.9).

**Names carry their module, sometimes.** A JSON member name is either simple (`ipv4`) or prefixed
with the name of the module that defines it (`srl_nokia-interfaces:interface`). The prefix is
required for every member of a top-level object, and wherever a node comes from a different module
than its parent, as when one module **augments** (adds nodes to) another's tree (RFC 7951 §4).
Inside one module, the simple form is required. The `as json` output in Part 1 starts at the
interface entry rather than at the root, and its names are all simple. Code that sends JSON to a
router as a whole document, from the root, has to apply the prefix rule itself.

</details>

```mermaid
flowchart TD
  R["/ (root)"] --> IF["interface [list, key: name]"]
  IF --> E1["ethernet-1/1"]
  E1 --> AS["admin-state (config true)"]
  E1 --> OS["oper-state (config false)"]
  E1 --> SUB["subinterface [list, key: index]"]
  SUB --> S0["0"]
  S0 --> IP4["ipv4 (container)"]
  IP4 --> ADDR["address [list, key: ip-prefix]"]
```

YANG also carries validation rules. Like foreign keys in a database, they are checked before any change touches forwarding:

- **`leafref`** (RFC 7950 §9.9): a leaf's value must point to an entry that actually exists elsewhere in the tree. Binding `ethernet-1/2.0` to `network-instance default` (a network instance is a virtual routing instance with its own interfaces and route table, [SR Linux Configuration Basics: Network-instances](https://documentation.nokia.com/srlinux/25-7/books/config-basics/network-instances.html)) only validates if `ethernet-1/2` and its `subinterface 0` exist in the candidate.
- **`must`** (RFC 7950 §7.5.3): a cross-field rule, written in XPath, the path and expression language YANG borrows from Extensible Markup Language (XML). RFC 7950's own example (§7.5.4.3) refuses an interface whose type is `ethernet` unless its MTU (maximum transmission unit) is 1500: `must 'ifType != "ethernet" or ifMTU = 1500'`.
- **`when`** (RFC 7950 §7.21.5): makes a branch valid only when another leaf has a specific value (for example, Virtual LAN (VLAN) tagging leaves).

### NMDA datastores and atomic transactions

RFC 8342 defines NMDA. It splits the router's tree into separate **datastores**, so unfinished edits never leak into production.

NMDA fixed a real problem with the older datastore model, which made modelers describe each object twice, once as configuration and once as state, often in two separate branches of the tree. RFC 8342 (March 2018) says separate branches were operationally complicated and hurt the readability of modules, and that the relationship between the two branches was not machine readable.

Its answer is to define each object once in the schema and let separate instances of it appear in different datastores, one for the configured value and one for the value in use ([RFC 8342 §2](https://www.rfc-editor.org/rfc/rfc8342.html#section-2)). The trade-off is that one path can now hold different values in different datastores, so a program has to know which datastore it is reading.

The datastores, each with its job:

- **`candidate`** (RFC 8342 §5.1.2): a private or shared draft where you stage additions and deletions without affecting forwarding.
- **`running`** (RFC 8342 §5.1.3): the active configuration the router has accepted.
- **`intended`** (RFC 8342 §5.1.4): the running configuration after system expansion (such as templates applied or inactive nodes removed). This lab reads only `candidate`, `running` and `state`.
- **`operational` / `state`** (RFC 8342 §5.3): a read-only tree combining applied configuration with live hardware and protocol state (link status, counters, learned neighbors, routes).

```mermaid
flowchart LR
  C["candidate<br/>(private draft)"] -->|"commit validate<br/>(schema + leafref check)"| V{"Valid?"}
  V -->|no| X["Rejected<br/>running untouched"]
  V -->|"yes: commit now"| R["running<br/>(active config)"]
  R --> S["state<br/>(applied config + live telemetry)"]
```

When you run `commit now`, the router checks the entire candidate against every YANG type, `leafref` and `must` rule. Then it swaps the candidate into `running` as one **atomic transaction**. Either every change succeeds together, or none of them takes effect.

Picture it with this lab's Task 3. You enter `candidate` on `r1` and stage a new loopback `lo0` with `10.255.10.1/32`. You also bind `lo0.0` into `network-instance default`. While you edit, read the `diff`, or dry-run `commit validate`, `running` and the forwarding plane stay completely untouched. Only `commit now` changes them, and it applies both edits together.

Once `commit now` succeeds, `running` holds your new configuration. `state` shows those applied leaves merged with live `config false` data, such as `oper-state: "up"`, `ifindex`, `last-change` and packet counters. So one read of `state` shows both what you asked for (`admin-state`) and what really happened (`oper-state` and `oper-down-reason`).

## Part 1 — Walking the YANG tree behind the CLI

### Why the CLI and JSON are the same tree

On a traditional router, the CLI is hand-written code and any Application Programming Interface (API) is bolted on afterwards, so features appear in one but not the other. On a model-driven operating system like SR Linux, the YANG tree is the single source of truth: the CLI is generated directly from the schema.

Every `set /` path you type, every indented block `info` prints, and every JSON object `info | as json` returns comes from the same tree nodes. You can print the schema itself with `tree`: it shows containers, lists and leaves in their hierarchy.

```show
title: Three views of the same YANG tree
text: "ethernet-1/1 on r1, read from running (what you configured) and from state (what the router reports), before and after Task 1."
simplifies: "Six leaves of the interface, from the JSON printed below; the candidate step is left out, because Task 1 commits at once."
scene:
  type: table
  from: "auto-yang, SR Linux v25.10.1: r1's info from running / state | as json, printed below"
tables:
  "r1: interface ethernet-1/1":
    columns: [leaf, "what you set (running)", "what r1 reports (state)"]
    rows:
      - [admin-state, enable, enable]
      - [ip-prefix, 10.0.1.0/31, 10.0.1.0/31]
simulate:
  - caption: "Before Task 1, running holds only what was configured: the port is enabled and has one address. No description yet."
    mark: {"r1: interface ethernet-1/1": {admin-state: info, ip-prefix: info}}
  - caption: "Task 1 commits description primary-to-r2. It is now in running, and state repeats it under the same path."
    tables: {"r1: interface ethernet-1/1": {set: [[description, primary-to-r2, primary-to-r2]]}}
    mark: {"r1: interface ethernet-1/1": {description: ok}}
  - caption: "State also holds leaves only the router fills in (config false, read-only): the link is up, and the address was configured by hand (static) and is ready to use (preferred)."
    tables:
      "r1: interface ethernet-1/1":
        set:
          - [oper-state, "(read-only)", up]
          - [address origin, "(read-only)", static]
          - [address status, "(read-only)", preferred]
    mark: {"r1: interface ethernet-1/1": {oper-state: info, address origin: info, address status: info}}
  - caption: "And defaults nobody typed: mtu 9232 shows in state only. Same paths in both views; only state answers whether it works."
    tables: {"r1: interface ethernet-1/1": {set: [[mtu, "(default, not set)", "9232"]]}}
    mark: {"r1: interface ethernet-1/1": {mtu: muted}}
```

First, inspect the schema under `/interface` on `r1` and read `ethernet-1/1` from `running` in both flat and JSON views:

```on:r1
tree /interface
info flat from running interface ethernet-1/1
info from running interface ethernet-1/1 | as json
```

```vendors
junos:
  cmd: |
    # configuration mode: the same config as set lines
    show interfaces ge-0/0/0 | display set
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli/topics/topic-map/junos-configuartion-viewing.html
```

```text
interface
+-- description
+-- admin-state
+-- mtu
+-- loopback-mode
+-- vlan-tagging
+-- tpid
+-- breakout-mode
|  +-- num-breakout-ports
|  +-- breakout-port-speed
+-- transceiver
|  +-- tx-laser
|  +-- ddm-events
+-- ethernet
|  +-- aggregate-id
|  +-- dac-link-training
|  +-- lacp-port-priority
|  +-- port-speed
...
```

In `tree` output, every branch (`+--`) is a YANG container or leaf under `/interface`. These are the same paths you use in `set /` and in JSON. Compare the `running` JSON you just printed:

```text
{
  "name": "ethernet-1/1",
  "admin-state": "enable",
  "subinterface": [
    {
      "index": 0,
      "ipv4": {
        "admin-state": "enable",
        "address": [
          {
            "ip-prefix": "10.0.1.0/31"
          }
        ]
      }
    }
  ]
}
```

Notice how directly the JSON mirrors the YANG schema: `subinterface` and `address` are JSON arrays because they are YANG **lists** (even when each holds only one entry), keyed by `"index": 0` and `"ip-prefix": "10.0.1.0/31"`. Only explicitly configured `config true` leaves appear here.

**Predict:** If you run `info from running interface ethernet-1/1 | as json` and then `info from state interface ethernet-1/1 | as json`, which fields will appear only in `state`, and what happens if you try to `set` one of them?

**Task 1.** On `r1`, set the description of `ethernet-1/1` to `primary-to-r2` in candidate mode and commit it.

```on:r1
enter candidate
set / interface ethernet-1/1 description primary-to-r2
commit now
```

```vendors
junos:
  cmd: |
    # configuration mode, then commit
    set interfaces ge-0/0/0 description primary-to-r2
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/interfaces-fundamentals/topics/topic-map/physical-interface-properties.html
```

Verify the change in both `running` (as JSON) and `state`:

```on:r1
info from running interface ethernet-1/1 | as json
info from state interface ethernet-1/1 | as json
```

```vendors
junos:
  cmd: show interfaces ge-0/0/0 terse
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-interfaces-terse.html
```

### What happened

The `running` JSON contains only the leaves you configured: `name`, `description`, `admin-state`, and `subinterface`. The `state` JSON contains all of those **plus** `config false` operational leaves filled in by the router:

| Field in `state` JSON | Meaning |
|---|---|
| `oper-state` | Live link state (`"up"` or `"down"`), determined by hardware/veth carrier and admin state |
| `ifindex` | Internal numeric interface index assigned by the router |
| `mtu` | Active MTU (default `9232` bytes on SR Linux Ethernet ports) |
| `last-change` | Coordinated Universal Time (UTC) timestamp of the most recent `oper-state` transition |
| `statistics.in-packets` / `in-octets` | 64-bit packet and byte counters, encoded as JSON strings per RFC 7951 §6.1 so 64-bit precision is never lost |
| `subinterface[].ipv4.address[].origin` / `status` | Where the IPv4 prefix came from (`"static"`) and whether it is `"preferred"` for forwarding |

The CLI is a projection of the YANG tree. So the path `/interface[name=ethernet-1/1]/description` works the same whether you type it in `sr_cli`, read it as JSON, or send it over gNMI in the next lab. You cannot `set / interface ethernet-1/1 oper-state up` because `oper-state` is `config false` in the YANG schema.

#### What `r1` printed

This is `r1` after Task 1. The flat view prints every configured leaf as one full path:

```text
r1# info flat from running interface ethernet-1/1
set / interface ethernet-1/1 description primary-to-r2
set / interface ethernet-1/1 admin-state enable
set / interface ethernet-1/1 subinterface 0 ipv4 admin-state enable
set / interface ethernet-1/1 subinterface 0 ipv4 address 10.0.1.0/31
```

Read each line left to right as a walk down the tree: the `interface` list, the entry whose key is
`ethernet-1/1`, then a leaf (`description`), or further down through `subinterface 0` and the `ipv4`
container to a leaf or a list entry. A script can send exactly these paths; nothing depends on how a
screen is laid out. The schema itself, the tree every interface follows:

```text
r1# tree /interface
interface
+-- description
+-- admin-state
+-- mtu
+-- loopback-mode
+-- vlan-tagging
+-- tpid
+-- breakout-mode
|  +-- num-breakout-ports
|  +-- breakout-port-speed
...
```

Whether the port is actually up is state, read from the other datastore with the same path:

```text
r1# info flat from state interface ethernet-1/1 oper-state
/ interface ethernet-1/1 oper-state up
```

The same interface read from both datastores as JSON. `running` first, then `state` (trimmed where `...` stands):

```text
r1# info from running interface ethernet-1/1 | as json
{
  "name": "ethernet-1/1",
  "description": "primary-to-r2",
  "admin-state": "enable",
  "subinterface": [
    {
      "index": 0,
      "ipv4": {
        "admin-state": "enable",
        "address": [
          {
            "ip-prefix": "10.0.1.0/31"
          }
        ]
      }
    }
  ]
}
```

```text
r1# info from state interface ethernet-1/1 | as json
{
  "name": "ethernet-1/1",
  "description": "primary-to-r2",
  "admin-state": "enable",
  "mtu": 9232,
  "loopback-mode": "none",
  "ifindex": 16382,
  "oper-state": "up",
  "last-change": "2026-12-09T05:12:30.964Z (31 seconds ago)",
...
  "statistics": {
    "in-packets": "10",
    "in-octets": "953",
...
    "out-packets": "9",
    "out-octets": "1035",
...
    "carrier-transitions": "1"
  },
...
  "subinterface": [
    {
      "index": 0,
      "type": "routed",
      "admin-state": "enable",
      "ip-mtu": 1500,
      "name": "ethernet-1/1.0",
      "ifindex": 1,
      "oper-state": "up",
...
      "ipv4": {
        "admin-state": "enable",
        "allow-directed-broadcast": false,
        "address": [
          {
            "ip-prefix": "10.0.1.0/31",
            "origin": "static",
            "primary": [null],
            "status": "preferred"
          }
        ],
...
```

`running` holds exactly what was configured: the new description, `admin-state`, and the one
address, keyed by `ip-prefix`. The `state` reply for the same path was 196 lines long. It repeats
those leaves and adds two kinds of others: configuration leaves at their default values, which
nobody set (`mtu 9232`, `loopback-mode`, `ip-mtu 1500`), and `config false` leaves only the router
can fill in: `ifindex`, `oper-state`, `last-change`, the `statistics` counters, and the address's
`origin` and `status`. Numbers such as the counters come back as strings, because YANG's 64-bit
integer types are encoded as strings in JSON.

<details class="deeper"><summary>Going deeper: defaults, and why mtu shows in state but not in running</summary>

A YANG leaf can carry a `default` statement (RFC 7950 §7.6.1). When nobody configures the leaf, the
server behaves as if it held the default, but `running` does not store it: running holds only what
someone set. That is why `mtu` is missing from your `running` JSON and present in `state` as
`9232`: state reports the value in use, wherever it came from.

This matters to automation in two ways:

- **Diffs.** Compare desired configuration with `running`, not with `state`; otherwise every
  default looks like drift. `auto-config-as-code` relies on this.
- **Explicit versus implicit.** A program that sets `mtu 9232` explicitly writes it into running.
  The forwarding result is the same, but a later change of the platform default no longer applies
  to that port. Teams usually decide once whether their intent files carry defaults or not.

The Network Configuration Protocol (NETCONF) and RESTCONF make the choice explicit with a "with-defaults" option (RFC 6243):
`report-all`, `trim`, `explicit` or `report-all-tagged` (RFC 6243 §3). gNMI has no such option; each server documents its behavior.

</details>

> **Think about it:** Why does `info from state` include the applied `admin-state` and `description` alongside `oper-state`, instead of keeping configuration and state in two completely disjoint trees?

```quiz
question: "Which fields appear in info from state for ethernet-1/1 but not in info from running?"
choices:
  - text: "config false leaves such as oper-state, ifindex, last-change and statistics"
    correct: true
    why: "running holds only what you configured; state adds what the router measures."
  - text: "description and admin-state"
    why: "Those are configuration, so they're in both."
  - text: "None; both views show the same tree"
    why: "They share a schema, but state adds operational leaves."
```

```quiz
question: "Why are 64-bit counters like in-octets encoded as JSON strings?"
choices:
  - text: "So 64-bit precision is never lost in JSON parsers that store numbers as doubles (RFC 7951)"
    correct: true
    why: "Large integers can round in floating-point numbers; strings keep every digit."
  - text: "Because counters can contain letters"
    why: "Counters are plain integers; the string is only an encoding choice."
  - text: "To mark them as config false"
    why: "config false is a schema property, not an encoding."
```

## Part 2 — Configuration versus operational state

### Why "commit succeeded" does not mean "it works"

A common automation mistake is checking only whether a configuration push returned OK. Committing `admin-state enable` only updates `running` — it records what you *asked for*. Whether the link actually came up depends on the cable, the optics, and the router at the far end.

That is why NMDA (RFC 8342 §5.3) keeps `running` and `operational` (`state`) separate. Right now, `r1` has `ethernet-1/2` disabled while `r2` already has `ethernet-1/2` enabled with `10.0.2.1/31`. Look at `r1`'s `state` datastore before touching it:

```on:r1
info from state interface ethernet-1/2 | as json
```

```vendors
junos:
  cmd: show interfaces ge-0/0/1 terse
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-interfaces-terse.html
```

```text
{
  "name": "ethernet-1/2",
  "admin-state": "disable",
  "mtu": 9232,
  "ifindex": 49150,
  "oper-state": "down",
  "oper-down-reason": "port-admin-disabled",
  "statistics": {
    "in-packets": "6",
    "in-discarded-packets": "5",
    "out-packets": "0"
  },
  ...
}
```

Read those fields together:

- `admin-state: "disable"` is the applied configuration from `running`.
- `oper-state: "down"` is the live operational truth, and `oper-down-reason: "port-admin-disabled"` tells an operator or script *why* it is down (as opposed to a lost signal or a missing transceiver).
- `in-discarded-packets` counts frames from `r2` that `r1` drops while the port is administratively disabled. `out-packets` stays `"0"` because `r1` transmits nothing.
- The counters are cumulative since the port came up, so your numbers will differ. One deploy showed `6` and `5`. Another, half a minute after start, showed `8` and `7` (5 broadcast and 3 multicast frames from `r2`).

<details class="deeper"><summary>Going deeper: how oper-state is decided, and the standard's richer states</summary>

An interface is operationally up only when every layer under it agrees: the port is
administratively enabled, the transceiver is present and its laser on, the far end's signal arrives
(carrier), and, for a subinterface, its parent port is up. SR Linux reduces this to `oper-state`
`up` or `down` plus `oper-down-reason`, and stamps `last-change` each time the value flips. A
script that sees `down` reads the reason before deciding whether it caused the problem or must call
someone to replace an optic.

The IETF interface model (RFC 8343, which carries over the older Interfaces Management Information Base (MIB), RFC 2863) has more
values for `oper-status`: `up`, `down`, `testing`, `unknown`, `dormant` (waiting for an external
event), `not-present` (hardware missing) and `lower-layer-down` (a subinterface whose port is down).
OpenConfig uses the same list. A multi-vendor tool must map each vendor's states to one vocabulary.

On this lab's containers, links are virtual Ethernet (veth) pairs with no laser, and `r2`
reports `oper-state: up` while `r1`'s port is disabled (see Implementation notes). On real optics,
`r2` would go down too, with a reason that points at loss of signal.

</details>

```show
title: Enabling the backup link aligns running intent with live state
text: "Simulated. r1 holds e1-2 admin-disabled (oper-state down) until Task 2 commits admin-state enable."
start:
  links: {r1:e1-2: down}
  ports:
    r1:e1-2: {text: "admin: disable", tone: bad}
    r2:e1-2: {text: "10.0.2.1/31", tone: warn}
tables:
  "r1: ethernet-1/2 state":
    columns: [leaf, value]
    rows:
      - [admin-state, disable]
      - [oper-state, down]
      - [oper-down-reason, port-admin-disabled]
simulate:
  - caption: "r1 commits admin-state enable, 10.0.2.0/31, and binds ethernet-1/2.0 to network-instance default."
    ports: {r1:e1-2: {text: "admin: enable", tone: info}}
    tables:
      "r1: ethernet-1/2 state":
        set:
          - [admin-state, enable]
  - caption: "r1 brings ethernet-1/2 operationally up and clears oper-down-reason. Internet Control Message Protocol (ICMP) pings to 10.0.2.1 now succeed."
    links: {r1:e1-2: up}
    send:
      - {from: r1, to: r2, label: "ICMP echo 10.0.2.1", color: "#e8590c"}
      - {from: r2, to: r1, label: "ICMP reply 10.0.2.0", color: "#c2255c", at: 0.7}
    ports:
      r1:e1-2: {text: "oper: up", tone: ok}
      r2:e1-2: {text: "oper: up", tone: ok}
    tables:
      "r1: ethernet-1/2 state":
        set:
          - [oper-state, up]
          - [oper-down-reason, "(cleared)"]
```

```show
title: The backup port before and after Task 2
text: "What r1 printed for its backup port before and after the Task 2 commit."
simplifies: "Three leaves of the port and the ping's summary line; the rest of the state JSON is left out."
scene:
  type: table
  from: "auto-yang, SR Linux v25.10.1: r1's info flat from running / state and a ping, Task 2"
tables:
  "r1: interface ethernet-1/2":
    columns: [leaf, "what you set (running)", "what r1 reports (state)"]
    rows:
      - [admin-state, disable, disable]
      - [oper-state, "(read-only)", down]
      - [oper-down-reason, "(read-only)", port-admin-disabled]
      - [ping 10.0.2.1, "", 0 of 3 replies]
simulate:
  - caption: "Before Task 2 the port is switched off in the configuration, so r1 reports it down, and says why: the port is disabled by an admin (port-admin-disabled). Pings to r2 get no reply."
    mark: {"r1: interface ethernet-1/2": {oper-down-reason: warn, ping 10.0.2.1: bad}}
  - caption: "Task 2 commits admin-state enable, the address 10.0.2.0/31 and the binding to network-instance default, in one transaction. Running now says enable."
    tables: {"r1: interface ethernet-1/2": {set: [[admin-state, enable, enable]]}}
    mark: {"r1: interface ethernet-1/2": {admin-state: ok}}
  - caption: "r1 brings the port up and drops the down reason from state: the leaf is simply gone."
    tables: {"r1: interface ethernet-1/2": {set: [[oper-state, "(read-only)", up], [oper-down-reason, "(read-only)", "(gone)"]]}}
    mark: {"r1: interface ethernet-1/2": {oper-state: ok, oper-down-reason: muted}}
  - caption: "The subinterface is in the default routing instance, so a ping from srbase-default reaches r2: 3 packets sent, 3 received."
    tables: {"r1: interface ethernet-1/2": {set: [[ping 10.0.2.1, "", 3 of 3 replies]]}}
    mark: {"r1: interface ethernet-1/2": {ping 10.0.2.1: ok}}
```

**Predict:** After you enable `ethernet-1/2` and assign `10.0.2.0/31` on `r1`, if you forget to bind `ethernet-1/2.0` to `network-instance default`, what will `oper-state` of `ethernet-1/2` show, and will a ping to `10.0.2.1` succeed?

**Task 2.** On `r1`, enable `ethernet-1/2`, set its description to `backup-to-r2`, configure `subinterface 0` with IPv4 address `10.0.2.0/31`, and bind `ethernet-1/2.0` to `network-instance default`.

```on:r1
enter candidate
set / interface ethernet-1/2 admin-state enable
set / interface ethernet-1/2 description backup-to-r2
set / interface ethernet-1/2 subinterface 0 ipv4 admin-state enable
set / interface ethernet-1/2 subinterface 0 ipv4 address 10.0.2.0/31
set / network-instance default interface ethernet-1/2.0
commit now
```

Inspect the live state on `r1` and run **Ping r2 backup link (10.0.2.1)** from **Tests** (or ping from `r1`'s shell):

```on:r1
info from state interface ethernet-1/2 | as json
```

```bash on:r1
ip netns exec srbase-default ping -c3 -W1 10.0.2.1
```

### What happened

Once `r1` committed `admin-state enable`, its `oper-state` flipped from `down` to `up`, and `oper-down-reason` disappeared from its `state` datastore. (On this container `veth` link, `r2` already reported `oper-state: up`; Implementation notes explain how physical optics differ.)

Binding `ethernet-1/2.0` into `network-instance default` programmed the subinterface and its connected route `10.0.2.0/31` into the `srbase-default` routing table. That is why Internet Control Message Protocol (ICMP) pings to `10.0.2.1` now succeed. `r1`'s Address Resolution Protocol (ARP) neighbor entry for `10.0.2.1` also appears, under `subinterface[0].ipv4.arp.neighbor`.

Notice the automation pattern: you write to `running` (`admin-state`, `address`, `network-instance`), and you verify against `state` (`oper-state`, route table, counters). Without the `network-instance` binding, `ethernet-1/2` would still report `oper-state: up`, but pings in `srbase-default` would fail with network unreachable.

> **Think about it:** On SR Linux, a subinterface exists under `/interface` before it is attached to any `/network-instance`. Why did the YANG designers split interface definition from routing-instance membership instead of putting IP addresses directly inside `network-instance`?

```quiz
question: "You enable ethernet-1/2 with 10.0.2.0/31 but forget the network-instance binding. What do you see?"
choices:
  - text: "oper-state up, but a ping to 10.0.2.1 fails with network unreachable"
    correct: true
    why: "The port is up physically, but its subinterface isn't in the default routing table."
  - text: "oper-state down"
    why: "The port's link state doesn't depend on the binding."
  - text: "The commit is rejected"
    why: "An unbound subinterface is valid configuration; it just doesn't route."
```

```quiz
question: "What is the automation pattern this Part shows?"
choices:
  - text: "Write to running, verify against state"
    correct: true
    why: "Configuration is your intent; state shows whether it worked."
  - text: "Write to state, verify against running"
    why: "State is read-only."
  - text: "Write and verify in the candidate"
    why: "The candidate is a draft; it says nothing about the live router."
```

## Part 3 — Datastores, validation, and atomic transactions

### Why all-or-nothing commits prevent half-broken routers

When a script pushes five CLI commands one by one without a candidate datastore, commands 1–4 take effect immediately even if command 5 is invalid. The router is left in an untested intermediate state that no engineer ever designed.

A candidate datastore (RFC 8342 §5.1.2), paired with YANG validation (RFC 7950 §9.9 `leafref`, §7.5.3 `must`), turns a multi-path edit into an **atomic transaction**. You get four tools:

| Command | What it does |
|---|---|
| `diff` | shows the exact changes staged in the candidate |
| `commit validate` | dry-runs every schema and reference check, applies nothing |
| `discard now` | throws the draft away |
| `commit now` | validates, then applies everything together |

```show
title: Validation rejects a broken edit without touching running
text: Two edits staged together, one of them a broken reference, then Task 3's loopback committed in one transaction.
simplifies: The two candidate blocks are shown one command at a time; the set lines and the JSON of the last reply are trimmed.
scene: {type: terminal, host: "r1 (SR Linux)", prompt: "#", from: "auto-yang, SR Linux v25.10.1 (r1, a throwaway run of this lab)"}
simulate:
  - caption: "In one candidate: a valid description on lo0, and a binding to ethernet-1/9.0, which doesn't exist. diff shows both as + lines; the diff is only text."
    run:
      cmd: diff
      out: |2
              network-instance default {
        +         interface ethernet-1/9.0 {
        +         }
        +     }
        +     interface lo0 {
        +         description will-not-commit
              }
      hl: {"interface ethernet-1/9.0": warn, "description will-not-commit": info}
  - caption: "commit validate runs the YANG checks on the whole candidate. The pointer from network-instance (a leafref) finds no ethernet-1/9.0, so the transaction fails as a whole."
    run:
      cmd: commit validate
      out: |
        At line 5: Error in /network-instance[name=default]/interface[name=ethernet-1/9.0]:
            subinterface ethernet-1/9.0 not found
        Error: Validate failed
      hl: {"subinterface ethernet-1/9.0 not found": bad, "Validate failed": bad}
  - caption: "Task 3 stages lo0, its subinterface and its binding together. commit validate passes, because the leafref's target is in the same candidate."
    run: {cmd: commit validate, out: All changes are valid., hl: {All changes are valid.: ok}}
  - caption: "commit now runs the same checks again and applies the whole candidate in one transaction."
    run:
      cmd: commit now
      out: All changes have been committed. Leaving candidate mode.
      hl: {All changes have been committed.: ok}
  - caption: "The binding is live: lo0.0 is up in network-instance default."
    run:
      cmd: info from state network-instance default interface lo0.0 | as json
      out: |
        {
          "name": "lo0.0",
          "oper-state": "up",
          "index": "4"
        }
      hl: {'"oper-state": "up"': ok}
```

### What if you commit a broken reference?

Try it yourself on `r1`. Stage a valid description change on `lo0` *and* a broken reference to a subinterface that does not exist (`ethernet-1/9.0`), inspect `diff`, run `commit validate`, and then `discard now`:

```on:r1
enter candidate
set / interface lo0 description will-not-commit
set / network-instance default interface ethernet-1/9.0
diff
commit validate
discard now
```

```vendors
junos:
  cmd: |
    # configuration mode, after the set lines:
    show | compare
    rollback
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli/topics/topic-map/junos-configuration-managing.html
sros:
  cmd: |
    # MD-CLI candidate, after the changes:
    compare
    validate
    discard
  doc: https://documentation.nokia.com/sr/23-7-2/books/7x50-shared/md-cli-user/edit-configuration.html
```

SR Linux prints the exact path that failed its `leafref` check:

```text
Error in /network-instance[name=default]/interface[name=ethernet-1/9.0]:
    subinterface ethernet-1/9.0 not found
Error: Validate failed
```

**Predict:** `commit validate` is only a dry run. Suppose you had typed `commit now` instead. Would the valid `lo0` description have reached `running`?

Check with `info from running interface lo0`: nothing was written to `running`. `commit now` runs the same validation first, so it would have failed the same way, for the transaction as a whole.

**Task 3.** In a single candidate transaction on `r1`, create loopback `lo0` with `admin-state enable`, description `management-loopback`, `subinterface 0` carrying IPv4 `10.255.10.1/32`, and bind `lo0.0` into `network-instance default`. Review the `diff`, validate with `commit validate`, and commit with `commit now`.

```on:r1
enter candidate
set / interface lo0 admin-state enable
set / interface lo0 description management-loopback
set / interface lo0 subinterface 0 ipv4 admin-state enable
set / interface lo0 subinterface 0 ipv4 address 10.255.10.1/32
set / network-instance default interface lo0.0
diff
commit validate
commit now
```

Check the new loopback in `state` and its binding in `network-instance default`:

```on:r1
info from state interface lo0 | as json
info from state network-instance default interface lo0.0 | as json
```

```vendors
junos:
  cmd: show interfaces lo0 terse
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-interfaces-terse.html
```

```text
{
  "name": "lo0.0",
  "oper-state": "up",
  "index": "5"
}
```

Read the `network-instance default` output line by line:

- `"name": "lo0.0"` is the `leafref` key that links back to `/interface[name=lo0]/subinterface[index=0]`.
- `"oper-state": "up"` confirms the routing instance brought the subinterface up.
- `"index"` is its internal interface index within `default`.

### What happened

In the "what if" experiment, SR Linux checked the YANG `leafref` on `/network-instance/interface/name` against `/interface/subinterface`. It found no `ethernet-1/9.0` and rejected the entire candidate. Even the syntactically valid `lo0` description was never applied to `running`.

In Task 3, both branches (`/interface[name=lo0]` and `/network-instance[name=default]/interface[name=lo0.0]`) existed together inside the candidate, so `commit validate` succeeded and `commit now` applied both atomically in a single transaction. That all-or-nothing commit is the foundation for the rollback and configuration-as-code workflows in `auto-config-as-code`.

#### What `r1` printed

The "what if" experiment captured in this lab, sent as one block of six commands:

```text
r1# enter candidate
r1# set / interface lo0 description will-not-commit
r1# set / network-instance default interface ethernet-1/9.0
r1# diff
      network-instance default {
+         interface ethernet-1/9.0 {
+         }
+     }
+     interface lo0 {
+         description will-not-commit
      }
r1# commit validate
At line 5: Error in /network-instance[name=default]/interface[name=ethernet-1/9.0]:
    subinterface ethernet-1/9.0 not found
Error: Validate failed
r1# discard now
All changes have been discarded. Leaving candidate mode.
```

`diff` compares the candidate with `running`: `+` lines are new. Both changes look harmless in the
diff, because the diff is only text. `commit validate` runs the YANG checks on the whole candidate
and the `leafref` from `network-instance` to an existing subinterface fails, so the transaction
fails as a whole: `info from running interface lo0` afterwards returns nothing, though the
description on its own was valid. The six commands were sent as one block, so `At line 5` points
at the fifth line, `commit validate`. The candidate in this lab is shared: until `discard now`, the
two uncommitted changes stay in it for the next session that enters candidate mode.

<details class="deeper"><summary>Going deeper: what SR Linux does between commit now and running</summary>

A commit is a short pipeline inside the router, and knowing its stages tells you where an error
message came from:

1. **Schema validation.** SR Linux's management server checks the whole candidate against the YANG
   models: types, ranges, patterns, keys, `leafref`, `must` and `when`. The error you saw for
   `ethernet-1/9.0` comes from this stage and names the failing path.
2. **Application validation.** The management server sends the change to every application that
   owns part of it (the interface manager, the routing process, the access control list (ACL) and quality of service (QoS) managers). Each checks
   what the model can't express, such as a hardware limit, and answers yes or no.
3. **Apply.** If every application said yes, the candidate becomes running and each application
   programs the change. If any said no, nothing is applied and you get that application's error.
4. **Record.** The commit is recorded in the router's state (under `system configuration`), with
   who made it and when. To go back later, you use a checkpoint (`auto-config-as-code`).

`commit validate` runs the validation without applying anything. `commit now` runs all four and leaves candidate
mode. Two more variants matter to automation and appear in `auto-config-as-code`: `commit
confirmed`, which rolls itself back unless accepted, and named checkpoints you can return to.

</details>

<details class="deeper"><summary>Going deeper: shared vs exclusive candidate datastores</summary>

SR Linux offers three kinds of candidate:

- **Shared.** Plain `enter candidate` opens this one, which every session edits together, so a commit by anyone carries everyone's staged edits.
- **Private.** `enter candidate private` gives your session its own draft, built on a **baseline**: a copy of running taken when you entered. If someone else commits meanwhile, your baseline is stale (the prompt shows `!`); it is updated at your commit, and SR Linux warns or errors for each node where your change and theirs conflict. Only your own changes are committed.
- **Exclusive.** `enter candidate exclusive` takes a lock, so nobody else can change the configuration until you leave.

Automated tools almost always use a private candidate or an atomic gNMI `Set` Remote Procedure Call (RPC): SR Linux runs each Set in a private, exclusive candidate of its own, so a Set fails while another session holds an exclusive lock.

</details>

```quiz
question: "commit validate rejects ethernet-1/9.0. Does lo0's description will-not-commit reach running?"
choices:
  - text: "No; the whole candidate is rejected, valid parts included"
    correct: true
    why: "A transaction is all or nothing."
  - text: "Yes; only the invalid line is skipped"
    why: "Skipping parts would leave a half-change."
  - text: "Yes, after the next commit of anything else"
    why: "Only if the candidate is fixed and committed; rejection doesn't stage it for later."
```

```quiz
question: "Why did Task 3's commit succeed when lo0.0 is bound into network-instance default?"
choices:
  - text: "Both the subinterface and its binding were in the same candidate, so the leafref found its target"
    correct: true
    why: "Validation runs on the whole candidate, so both branches count together."
  - text: "leafrefs aren't checked for loopbacks"
    why: "They are; ethernet-1/9.0 was rejected the same way."
  - text: "commit validate skipped the check"
    why: "It ran every check, and they all passed."
```

## Implementation notes

- **SR Linux vs RFC 8342 NMDA.** RFC 8342 defines four core datastores: `candidate`, `running`, `intended`, and `operational`. SR Linux exposes `candidate`, `running`, and `state` (its equivalent of `operational`, merging applied configuration with live state) plus `tools` for operational actions such as clearing counters.
- **SR Linux vs FRR.** FRR's `vtysh` applies each command as you type it by default (`configure terminal`). Since FRR 9 its `mgmtd` daemon keeps the configuration of the daemons it has converted (in FRR 10.4: `zebra`, `staticd`, `ripd` and `ripngd`) in YANG candidate and running datastores, with `mgmt commit check` and `mgmt commit apply` and a locked mode (`configure terminal file-lock`); Border Gateway Protocol (BGP) and Open Shortest Path First (OSPF) are still configured the classic way. FRR has no gNMI server, no `commit confirmed` and no named checkpoints, which is why this module's gNMI labs run on SR Linux. `auto-yang-frr` is this lab on FRR.
- **Container veth links vs physical optics.** On real hardware, disabling a port turns off the laser (`tx-laser: false`) and drops carrier on the far end too. On a container virtual Ethernet (`veth`) pair, `r1`'s `admin-state: disable` sets `r1`'s own `oper-state` to `down` (`oper-down-reason: port-admin-disabled`) and discards incoming frames (`in-discarded-packets`), while `r2`'s `oper-state` remains `up`.
- **Native vs OpenConfig YANG.** SR Linux ships native Nokia YANG models (`srl_nokia-*`) that cover the whole operating system; the CLI is generated from them. OpenConfig models are vendor-neutral schemas covering common features (interfaces, BGP, network instances); you will see the exact loaded YANG modules in `auto-gnmi`.

## Summary

- You read the YANG tree behind the command line. Every command, every line of output and every JSON
  object comes from the same tree, so a program can use the paths a person types.
- You compared running with state on the backup link. Running held what you asked for, and state
  added what only the router can fill in, such as the reason the port was down.
- A commit that succeeds proves the configuration was accepted. You proved the backup link worked by
  reading its operational state and sending a ping.
- An interface can be up and still carry no routed traffic. Its subinterface must also be bound to a
  network instance.
- One candidate with a valid description and a reference to a missing subinterface failed validation
  as a whole, and running never changed.
- You created a loopback and bound it to its network instance in one transaction, although the two
  sit in different branches of the tree.
- A shared candidate carries everyone's staged edits into the next commit. A private or exclusive
  candidate keeps your change separate.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Data model | Gives every setting and counter a fixed name, a fixed type and a fixed place in a tree | Why screen-scraping breaks |
| Module | One part of a schema, with its own unique namespace | YANG 1.1: containers, lists, keys, leaves, and constraints |
| List and key | A table of entries, each named uniquely by one or more key leaves | YANG 1.1: containers, lists, keys, leaves, and constraints |
| Config flag | Marks a node as writable configuration or read-only state | YANG 1.1: containers, lists, keys, leaves, and constraints |
| Path | The unambiguous route from the root to one value, with each list entry picked by its key | YANG 1.1: containers, lists, keys, leaves, and constraints |
| Leafref | A leaf whose value must point to an entry that exists elsewhere in the tree | YANG 1.1: containers, lists, keys, leaves, and constraints |
| Candidate | A draft where changes are staged without affecting forwarding | NMDA datastores and atomic transactions |
| Running | The active configuration the router has accepted | NMDA datastores and atomic transactions |
| State | SR Linux's operational datastore: applied configuration together with live state | NMDA datastores and atomic transactions |
| Atomic transaction | Either every change takes effect together or none does | NMDA datastores and atomic transactions |
| Validation dry run | Runs every schema and reference check on the candidate and applies nothing | Why all-or-nothing commits prevent half-broken routers |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check auto-yang
```

## Further consideration

1. A monitoring script reads `oper-state` from `info from state interface ethernet-1/1 | as json`. Why is that safer across software upgrades than parsing `show interface brief`?
2. An operator edits a router in `candidate shared` mode while an automation job commits a different change. What can go wrong, and how do private candidates or locks prevent it?
3. YANG `leafref` and `must` catch structural errors (missing interfaces, bad types) at commit time, but they cannot catch every network error. Give two examples of a configuration that passes `commit validate` yet still causes an outage.
4. Why does RFC 8342 keep `intended` separate from `operational` even when no templates are used? Think about a line card that is configured before it is physically plugged in.

## Background

**YANG.** RFC 6020, the first version of YANG, was published in October 2010 and edited by Martin
Bjorklund of Tail-f Systems ([RFC 6020](https://www.rfc-editor.org/rfc/rfc6020.html)).

## Reference

- [RFC 7950 §7.5–7.8, §7.5.3, §7.6.1, §7.21.1, §7.21.5, §9.9](https://www.rfc-editor.org/rfc/rfc7950.html): YANG 1.1 `container`, `leaf`, `leaf-list`, `list` and its `key` (§7.8, also the Concepts fold), `must`, `config`, `when`, leaf defaults and `leafref` definitions (Concepts, Parts 1–3).
- [RFC 7951 §4, §5.4, §6.1, §6.3, §6.4 and §6.9](https://www.rfc-editor.org/rfc/rfc7951.html): JSON encoding of 64-bit integer leaves as strings (§6.1, Concepts and Part 1); module-qualified member names, lists as arrays, booleans, enumerations, `empty` as `[null]` (Concepts fold).
- [RFC 8343 §5](https://www.rfc-editor.org/rfc/rfc8343.html#section-5): `oper-status` values of the IETF interface model (Part 2).
- [RFC 6243 §3](https://www.rfc-editor.org/rfc/rfc6243.html#section-3): with-defaults retrieval modes (Part 1).
- [OpenConfig interfaces model, `oper-status`](https://github.com/openconfig/public/blob/master/release/models/interfaces/openconfig-interfaces.yang): the same seven operational states as RFC 8343 (Part 2).
- [Nokia SR Linux 25.10 Configuration Basics: Configuration management](https://documentation.nokia.com/srlinux/25-10/books/config-basics/configuration-management.html): shared, private and exclusive candidates, baseline and the stale-baseline `!` in the prompt, `commit validate`, `commit now` (Parts 1–3).
- [Nokia SR Linux 25.7 System Management: gNMI](https://documentation.nokia.com/srlinux/25-7/books/system-mgmt/gnmi.html): each Set runs in a private exclusive candidate `gnmirpc-<n>` and fails while another exclusive session is active (Part 3).
- [Nokia SR Linux 21.11 data model reference: system](https://documentation.nokia.com/srlinux/21-11/Data_Model_Reference/srl_nokia-system.html): commit records with user, type, status and time (Part 3).
- [SR Linux data center fabric blueprint: Fabric management (community guide, not Nokia documentation)](https://jerrodgerth.github.io/dc-blueprint/mgmt/mgmt-cli): YANG validation, then application validation, at commit (Part 3).
- [FRR mgmtd documentation](https://docs.frrouting.org/en/latest/mgmtd.html) and [FRR 9.0 release notes](https://github.com/FRRouting/frr/releases/tag/frr-9.0): `mgmt commit check/apply`, mgmtd introduced in 9.0; [mgmtd/mgmt_be_adapter.c (FRR 10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/mgmtd/mgmt_be_adapter.c): back ends `zebra`, `ripd`, `ripngd`, `staticd` (Implementation notes).
- [RFC 8342 §5](https://www.rfc-editor.org/rfc/rfc8342.html#section-5): Network Management Datastore Architecture (`candidate`, `running`, `intended`, `operational`) (Concepts, Parts 2–3).
- [Nokia SR Linux Configuration Basics](https://documentation.nokia.com/srlinux/): candidate, running, and state datastores, `tree`, `info`, `diff`, `commit validate`, and `commit now` (Parts 1–3).
- J. Schoenwaelder, ["RFC 3535: Overview of the 2002 IAB Network Management Workshop"](https://www.rfc-editor.org/rfc/rfc3535.html), May 2003: §2.4 (the CLI troublesome as a programmatic interface because of parsing) and §3 (operators' requirement of a clear distinction between configuration and operational state) (Concepts: why screen-scraping breaks).
- M. Bjorklund (Tail-f Systems), editor, ["RFC 6020: YANG"](https://www.rfc-editor.org/rfc/rfc6020.html), October 2010: §6 (C-like syntax chosen for readability) (Concepts: why screen-scraping breaks; Background).
- [RFC 8342 §2](https://www.rfc-editor.org/rfc/rfc8342.html#section-2), March 2018: the original datastore model required objects to be modeled twice; separate branches operationally complicated, hurting readability, their relationship not machine readable; objects defined once with instances in different datastores (Concepts: NMDA datastores).
