# YANG: the model behind the CLI

## Before you start

- `auto-primer`: the plain-English overview of data models, datastores, and transactions.
- `auto-reading-yang-datastores`: deeper dive into Yet Another Next Generation (YANG) 1.1 schema building blocks, validation constraints, and the Network Management Datastore Architecture (NMDA).
- `bgp-ebgp-fundamentals`: basic comfort with the SR Linux Command-Line Interface (CLI) and candidate mode.

## Scenario

Two edge routers, `r1` and `r2`, are connected by two point-to-point links. The primary link on `e1-1` (`10.0.1.0/31`) is already up and carrying traffic. A second backup link on `e1-2` (`10.0.2.0/31`) is cabled and configured on `r2`, but `r1` has `e1-2` administratively disabled with no address.

Both routers run Nokia SR Linux rather than Free Range Routing (FRR). SR Linux is built model-first around Yet Another Next Generation (YANG) schemas with separate candidate, running, and state datastores (and a built-in gRPC Network Management Interface (gNMI) server used in the next labs); FRR does not ship a native YANG management server.

In this lab you inspect the YANG tree behind SR Linux's CLI, separate configured intent from live operational state on the backup link, test how schema validation rejects a broken reference before it touches the running router, and bring up a new loopback in a single atomic transaction.

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| `r1` | Autonomous System (AS) 65001 edge (SR Linux) | `system0` `10.255.0.1/32`; `lo0` `10.255.10.1/32` (Task 3) | `e1-1` `10.0.1.0/31` → `r2`; `e1-2` `10.0.2.0/31` → `r2` (disabled at start) |
| `r2` | AS 65002 edge (SR Linux) | `system0` `10.255.0.2/32` | `e1-1` `10.0.1.1/31` → `r1`; `e1-2` `10.0.2.1/31` → `r1` |

## Concepts for this lab

### Why screen-scraping breaks

For decades, network scripts logged in over Secure Shell (SSH), typed a `show` command, and parsed the text meant for human eyes. That approach, called **screen-scraping**, breaks silently whenever a software release widens a column, renames a heading, or wraps a long interface name onto a second line. Worse, pushing configuration a line at a time over a CLI leaves the router half-configured if line 12 of 20 fails with a syntax error.

A **data model** solves both problems by giving every setting and every live counter a fixed name, a fixed data type, and a fixed place in a tree. Programs read and write structured data such as JavaScript Object Notation (JSON) instead of guessing where a text column starts. For the full background on YANG and datastores, see `auto-reading-yang-datastores`.

### YANG 1.1: containers, lists, keys, leaves, and constraints

YANG 1.1, defined in Request for Comments (RFC) 7950, is the schema language routers use to describe that tree. Each YANG **module** (such as `srl_nokia-interfaces`) owns a unique **namespace**, and every node inside it is one of five building blocks:

- **Container** (RFC 7950 §7.5): a branch that groups related items and holds no value of its own, such as `ipv4` or `statistics`.
- **List** (RFC 7950 §7.8): a repeating table of entries, such as `interface` or `address`. Every configuration list requires a **key** (RFC 7950 §7.8.2): one or more leaves that uniquely name each entry, such as `name` (`ethernet-1/1`) or `ip-prefix` (`10.0.1.0/31`).
- **Leaf** (RFC 7950 §7.6): a single typed value at the tip of a branch, such as `admin-state` (enumeration `enable` or `disable`), `mtu` (integer in range), or `oper-state` (`up` or `down`).
- **Leaf-list** (RFC 7950 §7.7): an array of simple typed values with no child containers, such as `phy-group-members`.
- **Config flag** (RFC 7950 §7.21.1): every node is marked `config true` (you can write it) or `config false` (read-only operational state populated by the router). Any child under a `config false` container is automatically read-only.

Every value in the tree has an unambiguous **path** from the root, with brackets selecting each list entry by its key. For example, `r1`'s primary Internet Protocol (IP) version 4 (IPv4) address lives at `/interface[name=ethernet-1/1]/subinterface[index=0]/ipv4/address[ip-prefix=10.0.1.0/31]`.

RFC 7951 (*JSON Encoding of Data Modeled with YANG*) defines the exact mechanical mapping from that YANG tree into JSON. Each container becomes a JSON object (`"ipv4": { ... }`), each list becomes a JSON array of objects (`"address": [ { "ip-prefix": "10.0.1.0/31" } ]`) even when it holds a single entry, and each leaf becomes a key-value pair typed by the schema.

One RFC 7951 rule catches almost every newcomer off guard: 64-bit integers (`int64` and `uint64`, used for high-speed packet and byte counters) are encoded as **JSON strings** such as `"in-packets": "6"` (RFC 7951 §6.1). Standard JavaScript parsers store JSON numbers as Institute of Electrical and Electronics Engineers (IEEE) 754 double-precision floats, which lose exact integer precision above $2^{53} - 1$; quoting 64-bit counters keeps every bit intact across languages.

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

YANG also encodes validation rules that act like database foreign keys before any change touches forwarding:

- **`leafref`** (RFC 7950 §9.9): requires a leaf's value to point to an entry that actually exists elsewhere in the tree. Binding `ethernet-1/2.0` to `network-instance default` only validates if `ethernet-1/2` and its `subinterface 0` exist in the candidate.
- **`must`** (RFC 7950 §7.19.3): enforces cross-field logic via XPath expressions, such as refusing overlapping subnets on two subinterfaces.
- **`when`** (RFC 7950 §7.21.5): makes a branch valid only when another leaf has a specific value (for example, Virtual LAN (VLAN) tagging leaves).

### NMDA datastores and atomic transactions

RFC 8342 defines the Network Management Datastore Architecture (NMDA), separating the router's tree into distinct **datastores** so unfinished edits never leak into production:

- **`candidate`** (RFC 8342 §5.1.2): a private or shared draft where you stage additions and deletions without affecting forwarding.
- **`running`** (RFC 8342 §5.1.3): the active configuration the router has accepted.
- **`intended`** (RFC 8342 §5.2): the running configuration after system expansion (such as templates applied or inactive nodes removed); SR Linux folds this into `running` and `state`.
- **`operational` / `state`** (RFC 8342 §5.3): a read-only tree combining applied configuration with live hardware and protocol state (link status, counters, learned neighbors, routes).

```mermaid
flowchart LR
  C["candidate<br/>(private draft)"] -->|"commit validate<br/>(schema + leafref check)"| V{"Valid?"}
  V -->|no| X["Rejected<br/>running untouched"]
  V -->|"yes: commit now"| R["running<br/>(active config)"]
  R --> S["state<br/>(applied config + live telemetry)"]
```

When you run `commit now`, the router validates the entire candidate against every YANG type, `leafref`, and `must` rule, and swaps it into `running` as one **atomic transaction**. Either every change succeeds together, or none of them takes effect.

Trace a concrete example to see how those datastores protect you. Suppose you enter `candidate` on `r1`, stage a new loopback `lo0` with `10.255.10.1/32`, and also bind `lo0.0` into `network-instance default`. While you edit, inspect `diff`, or dry-run `commit validate`, `running` and the forwarding plane remain completely untouched. If you mistype the binding as `ethernet-1/9.0`, validation catches the broken `leafref` and rejects the whole candidate — even the valid `lo0` definition never leaks into `running`.

Once `commit now` succeeds, `running` reflects your new configuration and `state` merges those applied leaves with live `config false` telemetry (such as `oper-state: "up"`, `ifindex`, `last-change`, and packet counters). Reading `state` therefore shows configured intent (`admin-state`) alongside operational reality (`oper-state` and `oper-down-reason`) in one place.

## Part 1 — Walking the YANG tree behind the CLI

### Why the CLI and JSON are the same tree

On a traditional router, the CLI is hand-written code and any Application Programming Interface (API) is bolted on afterwards, so features appear in one but not the other. On a model-driven operating system like SR Linux, the YANG tree is the single source of truth: the CLI is generated directly from the schema.

Every `set /` path you type, every indented block `info` prints, and every JSON object `info | as json` returns comes from the exact same tree nodes. You can inspect the schema itself from the CLI using `tree`, which prints containers, lists, and leaves in their exact hierarchy.

```show
title: Three views of the same YANG tree
text: "Simulated. One change to r1's YANG tree appears identically in flat CLI paths, indented blocks, and JSON."
tables:
  "r1: /interface[name=ethernet-1/1]":
    columns: [leaf, datastore, value]
    rows:
      - [admin-state, running, enable]
      - [description, running, "(unset)"]
      - [oper-state, state, up]
simulate:
  - caption: "You stage description primary-to-r2 in r1's candidate datastore. Running and state do not change yet."
    ports: {r1:e1-1: {text: "candidate edit", tone: warn}}
  - caption: "commit now validates the leaf type (string) and writes it into running, then state reflects the applied value."
    send:
      - {from: r1, to: r2, label: "link unchanged", color: "#2b8a3e"}
    ports: {r1:e1-1: {text: "primary-to-r2", tone: ok}}
    tables:
      "r1: /interface[name=ethernet-1/1]":
        set:
          - [description, running, primary-to-r2]
```

First, inspect the schema under `/interface` on `r1` and read `ethernet-1/1` from `running` in both flat and JSON views:

```on:r1
tree /interface
info flat from running interface ethernet-1/1
info from running interface ethernet-1/1 | as json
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

In `tree` output, every branch (`+--`) is a YANG container or leaf under `/interface`, matching the exact paths you use in `set /` and JSON. Compare the `running` JSON you just printed:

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

Verify the change in both `running` (as JSON) and `state`:

```on:r1
info from running interface ethernet-1/1 | as json
info from state interface ethernet-1/1 | as json
```

```vendors
junos:
  cmd: show interfaces ge-0/0/0 terse
  doc: https://www.juniper.net/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-interfaces-terse.html
```

### What happened

The `running` JSON contains only the leaves you configured: `name`, `description`, `admin-state`, and `subinterface`. The `state` JSON contains all of those **plus** `config false` operational leaves filled in by the router:

| Field in `state` JSON | Meaning |
|---|---|
| `oper-state` | Live link state (`"up"` or `"down"`), determined by hardware/veth carrier and admin state |
| `ifindex` | Internal numeric interface index assigned by the router |
| `mtu` | Active Maximum Transmission Unit (default `9232` bytes on SR Linux Ethernet ports) |
| `last-change` | Coordinated Universal Time (UTC) timestamp of the most recent `oper-state` transition |
| `statistics.in-packets` / `in-octets` | 64-bit packet and byte counters, encoded as JSON strings per RFC 7951 §6.1 so 64-bit precision is never lost |
| `subinterface[].ipv4.address[].origin` / `status` | Where the IPv4 prefix came from (`"static"`) and whether it is `"preferred"` for forwarding |

Because the CLI is a projection of the YANG tree, the exact path `/interface[name=ethernet-1/1]/description` works identically whether you type it in `sr_cli`, read it as JSON, or send it over gNMI in the next lab. You cannot `set / interface ethernet-1/1 oper-state up` because `oper-state` is `config false` in the YANG schema.

> **Think about it:** Why does `info from state` include the applied `admin-state` and `description` alongside `oper-state`, instead of keeping configuration and state in two completely disjoint trees?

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
  doc: https://www.juniper.net/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-interfaces-terse.html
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
- `oper-state: "down"` is the live operational truth, and `oper-down-reason: "port-admin-disabled"` tells an operator or script *why* it is down (as opposed to `no-carrier` or a missing transceiver).
- `in-discarded-packets` counts frames arriving from `r2` that `r1` drops while the port is administratively disabled, while `out-packets` stays `"0"` because `r1` transmits nothing.

```show
title: Enabling e1-2 aligns running intent with live state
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
  - caption: "r1 brings ethernet-1/2 operationally up and clears oper-down-reason. ICMP pings to 10.0.2.1 now succeed."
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

Once `r1` committed `admin-state enable`, `r1`'s `oper-state` flipped from `down` to `up` and `oper-down-reason` disappeared from `r1`'s `state` datastore (on this container `veth` link, `r2` already reported `oper-state: up`; see Implementation notes for how physical optics differ). Binding `ethernet-1/2.0` into `network-instance default` programmed the subinterface and its connected route `10.0.2.0/31` into the `srbase-default` routing table, so Internet Control Message Protocol (ICMP) pings to `10.0.2.1` now succeed and `r1`'s Address Resolution Protocol (ARP) neighbor entry for `10.0.2.1` appears under `subinterface[0].ipv4.arp.neighbor`.

Notice the automation pattern: you write to `running` (`admin-state`, `address`, `network-instance`), and you verify against `state` (`oper-state`, route table, counters). If you had omitted the `network-instance` binding, the physical interface `ethernet-1/2` would still report `oper-state: up`, while pings in `srbase-default` would fail with network unreachable.

> **Think about it:** On SR Linux, a subinterface exists under `/interface` before it is attached to any `/network-instance`. Why did the YANG designers split interface definition from routing-instance membership instead of putting IP addresses directly inside `network-instance`?

## Part 3 — Datastores, validation, and atomic transactions

### Why all-or-nothing commits prevent half-broken routers

When a script pushes five CLI commands one by one without a candidate datastore, commands 1–4 take effect immediately even if command 5 is invalid. The router is left in an untested intermediate state that no engineer ever designed.

A candidate datastore (RFC 8342 §5.1.2) paired with YANG validation (RFC 7950 §9.9 `leafref`, §7.19.3 `must`) turns a multi-path edit into an **atomic transaction**. You can inspect the exact changes with `diff`, dry-run all schema and reference checks with `commit validate`, discard a bad draft with `discard now`, or apply everything together with `commit now`.

```show
title: Validation rejects a broken leafref without touching running
text: "Simulated. A candidate referencing a missing interface fails commit validate; a valid multi-path candidate commits atomically."
tables:
  "r1: datastores":
    columns: [datastore, lo0.0, "default/interface"]
    rows:
      - [running, "(absent)", "e1-1.0, e1-2.0, system0.0"]
      - [candidate, "(clean)", "e1-1.0, e1-2.0, system0.0"]
simulate:
  - caption: "What-if test: candidate tries to bind non-existent ethernet-1/9.0 into network-instance default."
    ports: {r1:e1-1: {text: "invalid candidate", tone: bad}}
    tables:
      "r1: datastores":
        set:
          - [candidate, "(absent)", "+ ethernet-1/9.0 (broken leafref)"]
  - caption: "commit validate checks the YANG leafref constraint, rejects the draft, and leaves running untouched. discard now resets candidate."
    ports: {r1:e1-1: {text: "rejected · safe", tone: warn}}
    tables:
      "r1: datastores":
        set:
          - [candidate, "(clean)", "e1-1.0, e1-2.0, system0.0"]
  - caption: "Task 3 stages lo0.0 (10.255.10.1/32) and its default network-instance binding together. commit now applies both atomically."
    ports: {r1:e1-1: {text: "lo0.0 committed", tone: ok}}
    tables:
      "r1: datastores":
        set:
          - [running, "10.255.10.1/32", "e1-1.0, e1-2.0, system0.0, lo0.0"]
          - [candidate, "10.255.10.1/32", "e1-1.0, e1-2.0, system0.0, lo0.0"]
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

SR Linux prints the exact path that failed its `leafref` check:

```text
Error in /network-instance[name=default]/interface[name=ethernet-1/9.0]:
    subinterface ethernet-1/9.0 not found
Error: Validate failed
```

**Predict:** After `commit validate` rejects `ethernet-1/9.0`, does `interface lo0 description will-not-commit` exist in `running`?

Check with `info from running interface lo0` — nothing was written to `running` because validation failed for the transaction as a whole.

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
  doc: https://www.juniper.net/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-interfaces-terse.html
```

```text
{
  "name": "lo0.0",
  "oper-state": "up",
  "index": "5"
}
```

In the `network-instance default` output, `"name": "lo0.0"` is the `leafref` key linking back to `/interface[name=lo0]/subinterface[index=0]`, `"oper-state": "up"` confirms the routing instance brought the subinterface up, and `"index"` is its internal interface index within `default`.

### What happened

In the "what if" experiment, SR Linux checked the YANG `leafref` on `/network-instance/interface/name` against `/interface/subinterface`, found no `ethernet-1/9.0`, and rejected the entire candidate. Even the syntactically valid `lo0` description was never applied to `running`.

In Task 3, both branches (`/interface[name=lo0]` and `/network-instance[name=default]/interface[name=lo0.0]`) existed together inside the candidate, so `commit validate` succeeded and `commit now` applied both atomically in a single transaction — the foundation for rollback and configuration-as-code workflows in Lab 4 (`auto-config-as-code`).

<details class="deeper"><summary>Going deeper: shared vs exclusive candidate datastores</summary>

SR Linux supports both `enter candidate shared` (the default, where multiple sessions share one candidate) and `enter candidate private` / `enter candidate exclusive` (which locks the candidate so two operators or two automation pipelines cannot interleave edits into the same commit). Automated tools almost always use a private or locked candidate — or an atomic gNMI `Set` Remote Procedure Call (RPC), which opens and commits an implicit private candidate on the server.

</details>

## Implementation notes

- **SR Linux vs RFC 8342 NMDA.** RFC 8342 defines four core datastores: `candidate`, `running`, `intended`, and `operational`. SR Linux exposes `candidate`, `running`, and `state` (its equivalent of `operational`, merging applied configuration with live state) plus `tools` for operational actions such as clearing counters.
- **SR Linux vs FRR.** FRR uses traditional `vtysh` configuration commands backed by `/etc/frr/frr.conf`; commands take effect immediately as you type them, with no built-in candidate datastore, no `commit validate`, and no native gNMI/YANG management server. That is why this automation module runs on SR Linux.
- **Container veth links vs physical optics.** On real hardware, disabling a port turns off the laser (`tx-laser: false`) and drops carrier on the far end too. On a container virtual Ethernet (`veth`) pair, `r1`'s `admin-state: disable` sets `r1`'s own `oper-state` to `down` (`oper-down-reason: port-admin-disabled`) and discards incoming frames (`in-discarded-packets`), while `r2`'s `oper-state` remains `up`.
- **Native vs OpenConfig YANG.** SR Linux ships native Nokia YANG models (`srl_nokia-*`) that cover 100% of the operating system. OpenConfig models are vendor-neutral schemas covering common features (interfaces, Border Gateway Protocol (BGP), network instances); you will see the exact loaded YANG modules in `auto-gnmi`.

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

## Reference

- [RFC 7950 §7.5–7.8, §7.19.3, §7.21.1, §7.21.5, §9.9](https://www.rfc-editor.org/rfc/rfc7950): YANG 1.1 `container`, `leaf`, `leaf-list`, `list`, `key`, `must`, `config`, `when`, and `leafref` definitions (Concepts, Parts 1–3).
- [RFC 7951 §6.1](https://www.rfc-editor.org/rfc/rfc7951#section-6.1): JSON encoding of 64-bit integer leaves as strings (Part 1).
- [RFC 8342 §5](https://www.rfc-editor.org/rfc/rfc8342#section-5): Network Management Datastore Architecture (`candidate`, `running`, `intended`, `operational`) (Concepts, Parts 2–3).
- [Nokia SR Linux Configuration Basics](https://documentation.nokia.com/srlinux/): candidate, running, and state datastores, `tree`, `info`, `diff`, `commit validate`, and `commit now` (Parts 1–3).
