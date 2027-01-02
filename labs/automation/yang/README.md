# YANG: the model behind the CLI

## Introduction

**The problem.** For decades, network scripts logged in over Secure Shell (SSH), typed a `show` command, and parsed the text meant for human eyes. That approach, called **screen-scraping**, breaks silently. A software release widens a column, renames a heading, or wraps a long interface name onto a second line, and the parser reads garbage. Worse, pushing configuration a line at a time over a Command-Line Interface (CLI) leaves the router half-configured if line 12 of 20 fails with a syntax error.

**The answer: a data model.** A **data model** solves both problems by giving every setting and every live counter a fixed name, a fixed data type, and a fixed place in a tree. Programs read and write structured data such as JavaScript Object Notation (JSON) instead of guessing where a text column starts. For the full background on Yet Another Next Generation (YANG) and datastores, see `auto-reading-yang-datastores`.

**Where it came from.** Operators asked for exactly this a long time ago. At a 2002 Internet Architecture Board workshop, reported in Request for Comments (RFC) 3535, they called using a CLI as a programmatic interface troublesome, because its output has to be parsed, and they asked for configuration to be kept clearly apart from operational state ([RFC 3535 §2.4, §3](https://www.rfc-editor.org/rfc/rfc3535.html)). The standards that followed were the Network Configuration Protocol (NETCONF) and then YANG, first published as RFC 6020, which says YANG's C-like syntax "was chosen specifically for its readability": the time of people who read models was valued above that of the people who write them ([RFC 6020 §6](https://www.rfc-editor.org/rfc/rfc6020.html#section-6)). So the module text in the Concepts fold looks like a C program, with braces and semicolons.

YANG's first version, RFC 6020, was published in October 2010 and edited by Martin
Bjorklund of Tail-f Systems ([RFC 6020](https://www.rfc-editor.org/rfc/rfc6020.html)). `auto-primer`
tells the rest of that story.

**Where it's used today.** Router operating systems now put a data model at their center. Nokia
says SR Linux was designed from the ground up with YANG data modeling taking a central role, and
that every application on it, Nokia's or a user's, has a YANG model defining its configuration and
state ([Learn SR Linux: SR Linux and YANG](https://learn.srlinux.dev/yang/)). FRRouting (FRR), an
open-source routing suite, added a management daemon, `mgmtd`, in version 9.0, which keeps part of
its configuration as YANG data ([FRR 9.0 release notes](https://github.com/FRRouting/frr/releases/tag/frr-9.0)).

**Where this lab fits.** This is the first hands-on lab of the module *Model-driven operations and
telemetry*, after the readings `auto-primer` and `auto-reading-yang-datastores`. It shows the tree,
configuration versus state, and transactions on a live router. `auto-reading-gnmi-telemetry` and
`auto-gnmi` come next, and reach the same tree over the network.

## Before you start

- `auto-primer`: the plain-English overview of data models, datastores, and transactions.
- `auto-reading-yang-datastores`: deeper dive into Yet Another Next Generation (YANG) 1.1 schema building blocks, validation constraints, and the Network Management Datastore Architecture (NMDA).
<!-- only: srl -->
- `bgp-ebgp-fundamentals`: basic comfort with the SR Linux Command-Line Interface (CLI) and candidate mode.
<!-- /only -->
<!-- only: frr -->
- `bgp-ebgp-fundamentals-frr`: basic comfort with FRRouting (FRR) and its `vtysh` Command-Line Interface (CLI).
<!-- /only -->

## Scenario

<!-- only: srl -->
Two edge routers, `r1` and `r2`, are connected by two point-to-point links. The primary link on `e1-1` (`10.0.1.0/31`) is already up and carrying traffic. A second backup link on `e1-2` (`10.0.2.0/31`) is cabled and configured on `r2`, but `r1` has `e1-2` administratively disabled with no address.
<!-- /only -->
<!-- only: frr -->
Two edge routers, `r1` and `r2`, are connected by two point-to-point links. The primary link on `eth1` (`10.0.1.0/31`) is already up and carrying traffic. A second backup link on `eth2` (`10.0.2.0/31`) is cabled and configured on `r2`, but `r1` has `eth2` shut down with no address. `r1` also has a spare interface, `lo0`, with nothing configured on it yet.
<!-- /only -->

<!-- only: srl -->
Both routers run Nokia SR Linux. SR Linux is built model-first: every setting lives in YANG schemas, with separate candidate, running and state datastores. It also has a built-in gRPC Network Management Interface (gNMI) server, used in the next labs. FRRouting (FRR) has modeled part of its configuration in YANG since version 9, through its `mgmtd` daemon, but it has no gNMI server; `auto-yang-frr` teaches that version.
<!-- /only -->
<!-- only: frr -->
Both routers run FRR 10.4. Most people meet FRR as a classic line-by-line CLI. Since version 9, though, FRR has a management daemon, **`mgmtd`**. It keeps the configuration of FRR's interface and static-route daemons as YANG data, in separate candidate and running datastores. It also answers operational questions from YANG models.
<!-- /only -->

<!-- only: srl -->
In this lab you inspect the YANG tree behind SR Linux's CLI. You separate configured intent from live operational state on the backup link. You watch schema validation reject a broken reference before it touches the running router. Finally, you bring up a new loopback in a single atomic transaction.
<!-- /only -->
<!-- only: frr -->
In this lab you read the YANG tree behind FRR's CLI. You separate configured intent from live operational state on the backup link. You watch schema validation refuse a broken edit before it reaches the running router. Finally, you bring up a new loopback plus a static route in a single atomic transaction.
<!-- /only -->

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
<!-- only: srl -->
| `r1` | Autonomous System (AS) 65001 edge (SR Linux) | `system0` `10.255.0.1/32`; `lo0` `10.255.10.1/32` (Task 3) | `e1-1` `10.0.1.0/31` → `r2`; `e1-2` `10.0.2.0/31` → `r2` (disabled at start) |
| `r2` | AS 65002 edge (SR Linux) | `system0` `10.255.0.2/32` | `e1-1` `10.0.1.1/31` → `r1`; `e1-2` `10.0.2.1/31` → `r1` |
<!-- /only -->
<!-- only: frr -->
| `r1` | Autonomous System (AS) 65001 edge (FRR) | `lo` `10.255.0.1/32`; `lo0` `10.255.10.1/32` (Task 3) | `eth1` `10.0.1.0/31` → `r2`; `eth2` `10.0.2.0/31` → `r2` (shut down at start) |
| `r2` | AS 65002 edge (FRR) | `lo` `10.255.0.2/32` | `eth1` `10.0.1.1/31` → `r1`; `eth2` `10.0.2.1/31` → `r1` |
<!-- /only -->

## Concepts for this lab

### YANG 1.1: containers, lists, keys, leaves, and constraints

<!-- only: srl -->
YANG 1.1 is the schema language routers use to describe that tree. Request for Comments (RFC) 7950 defines it. A schema is split into **modules**, such as `srl_nokia-interfaces`, and each module owns a unique **namespace**. Every node inside a module is one of five building blocks:
<!-- /only -->
<!-- only: frr -->
YANG 1.1 is the schema language routers use to describe that tree. Request for Comments (RFC) 7950 defines it. A schema is split into **modules**, such as `frr-interface`, and each module owns a unique **namespace**. Every node inside a module is one of five building blocks:
<!-- /only -->

<!-- only: srl -->
- **Container** (RFC 7950 §7.5): a branch that groups related items and holds no value of its own, such as `ipv4` or `statistics`.
- **List** (RFC 7950 §7.8): a repeating table of entries, such as `interface` or `address`. Every configuration list requires a **key** (RFC 7950 §7.8.2): one or more leaves that uniquely name each entry, such as `name` (`ethernet-1/1`) or `ip-prefix` (`10.0.1.0/31`).
- **Leaf** (RFC 7950 §7.6): a single typed value at the tip of a branch, such as `admin-state` (enumeration `enable` or `disable`), `mtu` (integer in range), or `oper-state` (`up` or `down`).
- **Leaf-list** (RFC 7950 §7.7): an array of simple typed values with no child containers, such as `phy-group-members`.
- **Config flag** (RFC 7950 §7.21.1): every node is marked `config true` (you can write it) or `config false` (read-only operational state populated by the router). Any child under a `config false` container is automatically read-only.
<!-- /only -->
<!-- only: frr -->
- **Container** (RFC 7950 §7.5): a branch that groups related items and holds no value of its own, such as `state` or `ipv6-router-advertisements`.
- **List** (RFC 7950 §7.8): a repeating table of entries, such as `interface` or `ipv4-addrs`. Every configuration list requires a **key** (RFC 7950 §7.8.2): one or more leaves that uniquely name each entry, such as `name` (`eth1`) or the pair `ip` + `prefix-length` (`10.0.1.0`, `31`).
- **Leaf** (RFC 7950 §7.6): a single typed value at the tip of a branch, such as `description` (a string), `enabled` (a boolean), or `mtu` (an unsigned integer).
- **Leaf-list** (RFC 7950 §7.7): an array of simple typed values with no child containers.
- **Config flag** (RFC 7950 §7.21.1): every node is marked `config true` (you can write it) or `config false` (read-only operational state filled in by the router). Any child under a `config false` container is automatically read-only.
<!-- /only -->

<!-- only: srl -->
Every value in the tree has an unambiguous **path** from the root. Brackets pick each list entry by its key. For example, `r1`'s primary Internet Protocol (IP) version 4 (IPv4) address lives at `/interface[name=ethernet-1/1]/subinterface[index=0]/ipv4/address[ip-prefix=10.0.1.0/31]`.
<!-- /only -->
<!-- only: frr -->
Every value in the tree has an unambiguous **path** from the root, written in XPath, the path and expression language YANG borrows from Extensible Markup Language (XML). Brackets pick each list entry by its key. For example, `r1`'s primary Internet Protocol (IP) version 4 (IPv4) address lives under `/frr-interface:lib/interface[name="eth1"]/frr-zebra:zebra/ipv4-addrs`. The `frr-interface:` and `frr-zebra:` prefixes name the module that defines each part of the path.
<!-- /only -->

<!-- only: srl -->
RFC 7951 (*JSON Encoding of Data Modeled with YANG*) says exactly how that tree is written as JSON. Each container becomes a JSON object (`"ipv4": { ... }`). Each list becomes a JSON array of objects, even when it holds a single entry (`"address": [ { "ip-prefix": "10.0.1.0/31" } ]`). Each leaf becomes a key-value pair, typed by the schema.
<!-- /only -->
<!-- only: frr -->
That path also shows **augmentation** (RFC 7950 §7.17). The `frr-interface` module defines the generic interface list. The `frr-zebra` module, owned by FRR's `zebra` daemon, *adds* a `zebra` container to every interface, holding the parts zebra manages (addresses, `enabled`, counters). One tree, several modules, each owned by the daemon that implements it.
<!-- /only -->

<!-- only: srl -->
One RFC 7951 rule catches almost every newcomer off guard. 64-bit integers (`int64` and `uint64`, used for packet and byte counters) and `decimal64` values are written as **JSON strings**, such as `"in-packets": "6"` (RFC 7951 §6.1). The reason: standard JavaScript parsers store JSON numbers as Institute of Electrical and Electronics Engineers (IEEE) 754 double-precision floats. Those lose exact integer precision above $2^{53} - 1$. Quoting 64-bit counters keeps every digit intact, whatever language reads them.
<!-- /only -->
<!-- only: frr -->
RFC 7951 (*JSON Encoding of Data Modeled with YANG*) says exactly how that tree is written as JSON. Each container becomes a JSON object (`"state": { ... }`). Each list becomes a JSON array of objects, even when it holds a single entry (`"ipv4-addrs": [ { "ip": "10.0.1.0", "prefix-length": 31 } ]`). Each leaf becomes a key-value pair, typed by the schema. The first object in a tree, and any node from a different module than its parent, carries a module prefix (`"frr-zebra:zebra"`).

One RFC 7951 rule catches almost every newcomer off guard. 64-bit integers (`int64` and `uint64`, used for packet and byte counters) and `decimal64` values are written as **JSON strings**, such as `"in-packets": "6"` (RFC 7951 §6.1). The reason: standard JavaScript parsers store JSON numbers as Institute of Electrical and Electronics Engineers (IEEE) 754 double-precision floats. Those lose exact integer precision above $2^{53} - 1$. Quoting 64-bit counters keeps every digit intact, whatever language reads them. The FRR counters you read in this lab are 16- and 32-bit, so they stay plain numbers.
<!-- /only -->

<details class="deeper"><summary>Going deeper: from YANG text to JSON, rule by rule</summary>

<!-- only: srl -->
A YANG module is plain text. A list of addresses keyed by prefix, written the way RFC 7950 §7.8
shows lists, looks like this (a simplified sketch for teaching, not SR Linux's own module text):
<!-- /only -->
<!-- only: frr -->
A YANG module is plain text. A list of addresses, written the way RFC 7950 §7.8 shows lists, looks
like this (a simplified sketch for teaching, not FRR's own module text):
<!-- /only -->

<!-- only: srl -->
```text
list address {
  key "ip-prefix";
  leaf ip-prefix { type string; }
  leaf primary   { type empty; }
}
```
<!-- /only -->
<!-- only: frr -->
```text
list ipv4-addrs {
  key "ip prefix-length";
  leaf ip            { type string; }
  leaf prefix-length { type uint8; }
}
```
<!-- /only -->

RFC 7951 then fixes how each piece of an instance is written in JSON, type by type (the leaf names
in the examples are illustrations, not all from this lab's models):

| YANG | JSON | Example | RFC 7951 |
|---|---|---|---|
<!-- only: srl -->
| `list` | an array of objects, even with one entry | `"address": [ {"ip-prefix": "10.0.1.0/31"} ]` | §5.4 |
| `uint32` and smaller integers | a JSON number | `"index": 0` | §6.1 |
<!-- /only -->
<!-- only: frr -->
| `list` | an array of objects, even with one entry | `"ipv4-addrs": [ {"ip": "10.0.1.0", "prefix-length": 31} ]` | §5.4 |
| `uint32` and smaller integers | a JSON number | `"prefix-length": 31` | §6.1 |
<!-- /only -->
| `int64`, `uint64`, `decimal64` | a JSON *string* | `"in-packets": "6"` | §6.1 |
<!-- only: srl -->
| `enumeration` | a string holding the enum's name | `"admin-state": "enable"` | §6.4 |
<!-- /only -->
<!-- only: frr -->
| `enumeration` | a string holding the enum's name | `"oper-status": "up"` | §6.4 |
<!-- /only -->
| `boolean` | the literal `true` or `false` | `"enabled": true` | §6.3 |
<!-- only: srl -->
| `empty` (a flag with no value) | `[null]`, an array holding one null | `"primary": [null]` | §6.9 |
<!-- /only -->
<!-- only: frr -->
| `empty` (a flag with no value) | `[null]`, an array holding one null | `"shutdown": [null]` | §6.9 |
<!-- /only -->

The odd `[null]` exists because many languages treat a member whose value is `null` as absent; an
array with one null survives the round trip (RFC 7951 §6.9).

<!-- only: srl -->
**Names carry their module, sometimes.** A JSON member name is either simple (`ipv4`) or prefixed
with the name of the module that defines it (`srl_nokia-interfaces:interface`). The prefix is
required for every member of a top-level object, and wherever a node comes from a different module
than its parent, as when one module **augments** (adds nodes to) another's tree (RFC 7951 §4).
Inside one module, the simple form is required. The `as json` output in Part 1 starts at the
interface entry rather than at the root, and its names are all simple. Code that sends JSON to a
router as a whole document, from the root, has to apply the prefix rule itself.
<!-- /only -->
<!-- only: frr -->
**Names carry their module, sometimes.** A JSON member name is either simple (`zebra`) or prefixed
with the name of the module that defines it (`frr-zebra:zebra`). The prefix is required for every
member of a top-level object, and wherever a node comes from a different module than its parent, as
when one module **augments** (adds nodes to) another's tree; inside one module the simple form is
required (RFC 7951 §4). That's the rule behind the `"frr-zebra:zebra"` you'll see in Part 1.
<!-- /only -->

</details>

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
```mermaid
flowchart TD
  R["/frr-interface:lib (container)"] --> IF["interface [list, key: name]"]
  IF --> E1["eth1"]
  E1 --> D["description (config true)"]
  E1 --> ST["state (config false): if-index, mtu, phy-address"]
  E1 --> Z["frr-zebra:zebra (augment)"]
  Z --> EN["enabled (config true)"]
  Z --> ADDR["ipv4-addrs [list, key: ip + prefix-length]"]
  Z --> ZS["state (config false): up-count, down-count"]
```
<!-- /only -->

<!-- only: srl -->
YANG also carries validation rules. Like foreign keys in a database, they are checked before any change touches forwarding:
<!-- /only -->
<!-- only: frr -->
YANG also carries validation rules. Like foreign keys and constraints in a database, they are checked before any change touches forwarding:
<!-- /only -->

<!-- only: srl -->
- **`leafref`** (RFC 7950 §9.9): a leaf's value must point to an entry that actually exists elsewhere in the tree. Binding `ethernet-1/2.0` to `network-instance default` (a network instance is a virtual routing instance with its own interfaces and route table, [SR Linux Configuration Basics: Network-instances](https://documentation.nokia.com/srlinux/25-7/books/config-basics/network-instances.html)) only validates if `ethernet-1/2` and its `subinterface 0` exist in the candidate.
- **`must`** (RFC 7950 §7.5.3): a cross-field rule, written in XPath, the path and expression language YANG borrows from Extensible Markup Language (XML). RFC 7950's own example (§7.5.4.3) refuses an interface whose type is `ethernet` unless its MTU (maximum transmission unit) is 1500: `must 'ifType != "ethernet" or ifMTU = 1500'`.
- **`when`** (RFC 7950 §7.21.5): makes a branch valid only when another leaf has a specific value (for example, Virtual LAN (VLAN) tagging leaves).
<!-- /only -->
<!-- only: frr -->
- **Types and ranges** (RFC 7950 §9): an `ipv4-address` must match its pattern, and `prefix-length` for IPv4 must be 0–32.
- **`leafref`** (RFC 7950 §9.9): a leaf's value must point to an entry that actually exists elsewhere in the tree.
- **`must`** (RFC 7950 §7.5.3): a cross-field rule, written as an XPath expression. FRR's `frr-zebra` model, for example, says an IPv6 Router Advertisement lifetime must not be shorter than the advertisement interval.
- **`when`** (RFC 7950 §7.21.5): makes a branch valid only when another leaf has a specific value.
<!-- /only -->

### NMDA datastores and atomic transactions

RFC 8342 defines NMDA. It splits the router's tree into separate **datastores**, so unfinished edits never leak into production.

NMDA fixed a real problem with the older datastore model, which made modelers describe each object twice, once as configuration and once as state, often in two separate branches of the tree. RFC 8342 (March 2018) says separate branches were operationally complicated and hurt the readability of modules, and that the relationship between the two branches was not machine readable.

Its answer is to define each object once in the schema and let separate instances of it appear in different datastores, one for the configured value and one for the value in use ([RFC 8342 §2](https://www.rfc-editor.org/rfc/rfc8342.html#section-2)). The trade-off is that one path can now hold different values in different datastores, so a program has to know which datastore it is reading.

The datastores, each with its job:

<!-- only: srl -->
- **`candidate`** (RFC 8342 §5.1.2): a private or shared draft where you stage additions and deletions without affecting forwarding.
<!-- /only -->
<!-- only: frr -->
- **`candidate`** (RFC 8342 §5.1.2): a draft where you stage additions and deletions without affecting forwarding.
<!-- /only -->
- **`running`** (RFC 8342 §5.1.3): the active configuration the router has accepted.
<!-- only: srl -->
- **`intended`** (RFC 8342 §5.1.4): the running configuration after system expansion (such as templates applied or inactive nodes removed). This lab reads only `candidate`, `running` and `state`.
- **`operational` / `state`** (RFC 8342 §5.3): a read-only tree combining applied configuration with live hardware and protocol state (link status, counters, learned neighbors, routes).
<!-- /only -->
<!-- only: frr -->
- **`intended`** (RFC 8342 §5.1.4): the running configuration after system expansion (templates applied, inactive nodes removed). FRR has no templates, so its intended and running are the same.
- **`operational`** (RFC 8342 §5.3): a read-only tree of live state: link status, counters, learned neighbors, routes.
<!-- /only -->

<!-- only: srl -->
```mermaid
flowchart LR
  C["candidate<br/>(private draft)"] -->|"commit validate<br/>(schema + leafref check)"| V{"Valid?"}
  V -->|no| X["Rejected<br/>running untouched"]
  V -->|"yes: commit now"| R["running<br/>(active config)"]
  R --> S["state<br/>(applied config + live telemetry)"]
```
<!-- /only -->
<!-- only: frr -->
FRR's `mgmtd` keeps exactly three: `candidate`, `running` and `operational`. You can list them yourself with `show mgmt datastore all`.
<!-- /only -->

<!-- only: srl -->
When you run `commit now`, the router checks the entire candidate against every YANG type, `leafref` and `must` rule. Then it swaps the candidate into `running` as one **atomic transaction**. Either every change succeeds together, or none of them takes effect.
<!-- /only -->
<!-- only: frr -->
```mermaid
flowchart LR
  C["candidate<br/>(shared draft)"] -->|"each edit checked<br/>against the schema"| C
  C -->|"mgmt commit check<br/>mgmt commit apply"| R["running<br/>(active config)"]
  R -->|"daemons apply it"| O["operational<br/>(live state)"]
  B["bad edit"] -.->|"rejected, never<br/>enters candidate"| C
```
<!-- /only -->

<!-- only: srl -->
Picture it with this lab's Task 3. You enter `candidate` on `r1` and stage a new loopback `lo0` with `10.255.10.1/32`. You also bind `lo0.0` into `network-instance default`. While you edit, read the `diff`, or dry-run `commit validate`, `running` and the forwarding plane stay completely untouched. Only `commit now` changes them, and it applies both edits together.
<!-- /only -->
<!-- only: frr -->
When you run `mgmt commit apply`, `mgmtd` validates the whole candidate. It sends each part to the daemon that owns it (`zebra` for interfaces, `staticd` for static routes). Then it swaps the candidate into `running` as one **atomic transaction**. Either every change succeeds together, or none of them takes effect.
<!-- /only -->

<!-- only: srl -->
Once `commit now` succeeds, `running` holds your new configuration. `state` shows those applied leaves merged with live `config false` data, such as `oper-state: "up"`, `ifindex`, `last-change` and packet counters. So one read of `state` shows both what you asked for (`admin-state`) and what really happened (`oper-state` and `oper-down-reason`).
<!-- /only -->
<!-- only: frr -->
Picture it with this lab's Task 3. You open a locked configuration session on `r1`, stage a new address on `lo0`, and also stage a static route. While you edit, read the candidate, or dry-run `mgmt commit check`, `running` and the forwarding plane stay completely untouched. Only `mgmt commit apply` hands the changes to `zebra` and `staticd`, in one transaction.

`mgmtd` checks each edit against the schema *as it enters the candidate*. If one edit carries a value that breaks a type, range or `must` rule, the whole edit is refused, and none of it is written to the candidate. Other systems, such as Nokia SR Linux or a Network Configuration Protocol (NETCONF) server, defer some checks (`leafref`) to commit time instead. Both approaches guarantee the same thing: nothing invalid reaches `running`.

### Two ways to configure FRR

FRR began as a fork of Quagga: in April 2017 Packet Pushers reported that Quagga contributors including Cumulus Networks, 6WIND and BigSwitch Networks had split off to form the FRR community, frustrated by the pace of development ([Packet Pushers, "Free Range Routing Project Forks Quagga"](https://packetpushers.net/free-range-routing-project-forks-quagga/)). It is a suite of daemons: each major protocol runs in its own daemon and talks to a middleman daemon, zebra. FRR's documentation says this design means an error, crash or exploit in one protocol daemon will generally not affect the others ([FRR, About](https://docs.frrouting.org/en/latest/about.html)).

The management daemon adds one place for configuration on top of those separate daemons. Its documentation lists the gains: all management data consolidated in one entity, better control over configuration validation, commit and rollback, and the work of parsing and validating YANG data moved out of the individual daemons ([FRR, MGMTd](https://docs.frrouting.org/en/latest/mgmtd.html)). The Implementation notes list which daemons it covers in this lab's FRR release.

FRR's `vtysh` now has two configuration modes, and the difference is the whole point of this lab:

| You type | What happens |
|---|---|
| `configure terminal` | Every command is an **implicit commit**: `mgmtd` writes it to the candidate and commits it straight away. It feels like the classic FRR CLI, but every line still goes through YANG and lands in the commit history. |
| `configure terminal file-lock` | Your session **locks** the candidate and running datastores. Commands only stage changes in the candidate until you run `mgmt commit apply` (or throw them away with `mgmt commit abort`). This is the transactional mode. |

The candidate is **shared**: there is one per router. Changes you stage and do not commit or abort stay in it after you leave, and the next commit (anyone's) carries them into running. The lock exists so two people or two scripts cannot interleave edits into the same commit.
<!-- /only -->

## Part 1 — Walking the YANG tree behind the CLI

### Why the CLI and JSON are the same tree

<!-- only: srl -->
On a traditional router, the CLI is hand-written code and any Application Programming Interface (API) is bolted on afterwards, so features appear in one but not the other. On a model-driven operating system like SR Linux, the YANG tree is the single source of truth: the CLI is generated directly from the schema.
<!-- /only -->
<!-- only: frr -->
On a traditional router, the CLI is hand-written code and any Application Programming Interface (API) is bolted on afterwards, so features appear in one but not the other. In FRR's converted daemons the YANG tree is the single source of truth. The `interface eth1` / `description ...` command you type becomes an edit of `/frr-interface:lib/interface[name="eth1"]/description`. `show running-config` is printed back from the same tree.
<!-- /only -->

<!-- only: srl -->
Every `set /` path you type, every indented block `info` prints, and every JSON object `info | as json` returns comes from the same tree nodes. You can print the schema itself with `tree`: it shows containers, lists and leaves in their hierarchy.
<!-- /only -->
<!-- only: frr -->
```show
title: Three views of the same YANG tree
text: "Simulated. One change to r1's YANG tree appears identically in the CLI, the candidate, and running."
tables:
  "r1: /frr-interface:lib/interface[name=eth1]":
    columns: [leaf, datastore, value]
    rows:
      - [description, candidate, "(unset)"]
      - [description, running, "(unset)"]
      - [frr-zebra:zebra/ipv4-addrs, running, 10.0.1.0/31]
simulate:
  - caption: "You stage description primary-to-r2 in a locked session. Only the candidate changes."
    ports: {r1:eth1: {text: "candidate edit", tone: warn}}
    tables:
      "r1: /frr-interface:lib/interface[name=eth1]":
        set:
          - [description, candidate, primary-to-r2]
  - caption: "mgmt commit apply validates the candidate and writes it into running; zebra applies it to the interface."
    send:
      - {from: r1, to: r2, label: "link unchanged", color: "#2b8a3e"}
    ports: {r1:eth1: {text: "primary-to-r2", tone: ok}}
    tables:
      "r1: /frr-interface:lib/interface[name=eth1]":
        set:
          - [description, running, primary-to-r2]
```
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
First, ask `zebra` which YANG modules it implements. This is how a program discovers what a router can be asked about:
<!-- /only -->

<!-- only: srl -->
First, inspect the schema under `/interface` on `r1` and read `ethernet-1/1` from `running` in both flat and JSON views:
<!-- /only -->
<!-- only: frr -->
```on:r1
show yang module zebra
```
<!-- /only -->

<!-- only: srl -->
```on:r1
tree /interface
info flat from running interface ethernet-1/1
info from running interface ethernet-1/1 | as json
```
<!-- /only -->
<!-- only: frr -->
```text
 Flags: I - Implemented, D - Deviated

 Module                   Version  Revision    Flags  Namespace
 ----------------------------------------------------------------------------------------------------------
 ietf-yang-metadata       1.0      2016-08-05         urn:ietf:params:xml:ns:yang:ietf-yang-metadata
 yang                     1.1      2022-06-16  I      urn:ietf:params:xml:ns:yang:1
 ietf-inet-types          1.0      2013-07-15         urn:ietf:params:xml:ns:yang:ietf-inet-types
 ...
 frr-backend              1.1      2024-12-29  I      http://frrouting.org/yang/oper
 frr-filter               1.1      2019-07-04  I      http://frrouting.org/yang/filter
 frr-interface            1.1      2020-02-05  I      http://frrouting.org/yang/interface
 frr-vrf                  1.1      2019-12-06  I      http://frrouting.org/yang/vrf
 ietf-interfaces          1.1      2018-02-20         urn:ietf:params:xml:ns:yang:ietf-interfaces
 frr-route-map            1.1      2019-07-01  I      http://frrouting.org/yang/route-map
 frr-zebra                1.1      2019-06-01  I      http://frrouting.org/yang/zebra
 ...
 frr-routing              1.1      2019-08-15  I      http://frrouting.org/yang/routing
 frr-host                 1.1      2025-06-12  I      http://frrouting.org/yang/host
```
<!-- /only -->

<!-- only: srl -->
```vendors
junos:
  cmd: |
    # configuration mode: the same config as set lines
    show interfaces ge-0/0/0 | display set
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli/topics/topic-map/junos-configuartion-viewing.html
```
<!-- /only -->
<!-- only: frr -->
Each row is one module with its revision date (the module's version) and namespace. `I` means zebra *implements* it; a row without `I`, such as `ietf-inet-types`, is only imported for its type definitions. Next, see which daemon owns which part of the tree:
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
```on:r1
show mgmt yang-xpath-subscription /frr-interface:lib/interface
```
<!-- /only -->

<!-- only: srl -->
In `tree` output, every branch (`+--`) is a YANG container or leaf under `/interface`. These are the same paths you use in `set /` and in JSON. Compare the `running` JSON you just printed:
<!-- /only -->
<!-- only: frr -->
```text
XPath: '/frr-interface:lib/interface'
  -- Client: 'zebra'	config:1 notify:0 oper:1 rpc:0
    -- Adapter: 0xe8a6291c2c50
  -- Client: 'ripd'	config:1 notify:0 oper:0 rpc:0
  -- Client: 'ripngd'	config:1 notify:0 oper:0 rpc:0
  -- Client: 'staticd'	config:1 notify:0 oper:0 rpc:0
    -- Adapter: 0xe8a6291d4a50
```
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
`zebra` and `staticd` are connected (they have an `Adapter`). `ripd` and `ripngd` would like this data but aren't running here. `config:1` means the daemon receives configuration for this path, `oper:1` that it answers operational questions about it. Only `zebra` serves interface state.
<!-- /only -->

<!-- only: srl -->
Notice how directly the JSON mirrors the YANG schema: `subinterface` and `address` are JSON arrays because they are YANG **lists** (even when each holds only one entry), keyed by `"index": 0` and `"ip-prefix": "10.0.1.0/31"`. Only explicitly configured `config true` leaves appear here.
<!-- /only -->
<!-- only: frr -->
The schema itself is a plain text file. Open the `frr-zebra` module from `r1`'s shell and find the leaf that the `shutdown` command writes:
<!-- /only -->

<!-- only: srl -->
**Predict:** If you run `info from running interface ethernet-1/1 | as json` and then `info from state interface ethernet-1/1 | as json`, which fields will appear only in `state`, and what happens if you try to `set` one of them?
<!-- /only -->
<!-- only: frr -->
```bash on:r1
grep -n -B1 -A4 'leaf enabled' /usr/share/yang/frr-zebra.yang
```
<!-- /only -->

<!-- only: srl -->
**Task 1.** On `r1`, set the description of `ethernet-1/1` to `primary-to-r2` in candidate mode and commit it.
<!-- /only -->
<!-- only: frr -->
```text
2197-
2198:      leaf enabled {
2199-        type boolean;
2200-        description
2201-          "Interface admin status.";
2202-      }
```
<!-- /only -->

<!-- only: srl -->
```on:r1
enter candidate
set / interface ethernet-1/1 description primary-to-r2
commit now
```
<!-- /only -->
<!-- only: frr -->
Now read `r1`'s interfaces from the `running` datastore as JSON:
<!-- /only -->

<!-- only: srl -->
```vendors
junos:
  cmd: |
    # configuration mode, then commit
    set interfaces ge-0/0/0 description primary-to-r2
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/interfaces-fundamentals/topics/topic-map/physical-interface-properties.html
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show mgmt datastore-contents running xpath /frr-interface:lib json
```
<!-- /only -->

<!-- only: srl -->
Verify the change in both `running` (as JSON) and `state`:
<!-- /only -->
<!-- only: frr -->
```text
{
  "frr-interface:lib": {
    "interface": [
      {
        "name": "eth1",
        "frr-zebra:zebra": {
          "ipv4-addrs": [
            {
              "ip": "10.0.1.0",
              "prefix-length": 31
            }
          ]
        }
      },
      {
        "name": "eth2",
        "frr-zebra:zebra": {
          "enabled": false
        }
      },
      {
        "name": "lo",
        "frr-zebra:zebra": {
          "ipv4-addrs": [
            {
              "ip": "10.255.0.1",
              "prefix-length": 32
            }
          ]
        }
      }
    ]
  }
}
```
<!-- /only -->

<!-- only: srl -->
```on:r1
info from running interface ethernet-1/1 | as json
info from state interface ethernet-1/1 | as json
```
<!-- /only -->
<!-- only: frr -->
Notice how directly the JSON mirrors the YANG schema: `interface` and `ipv4-addrs` are JSON arrays because they are YANG **lists**, keyed by `"name"` and by `"ip"` + `"prefix-length"`. Only configured `config true` leaves appear here. The `shutdown` line in `r1`'s configuration became `"enabled": false`, and `lo0`, which has no configuration, is not in the list at all.

**Predict:** If you read `eth1` from the operational datastore with `show mgmt get-data`, which fields will appear that are not in `running`, and what happens if you try to write one of them?

**Task 1.** On `r1`, open a locked configuration session, set the description of `eth1` to `primary-to-r2`, compare the candidate with running, then check and commit it.

```on:r1
configure terminal file-lock
interface eth1
 description primary-to-r2
exit
do show mgmt datastore-contents candidate xpath /frr-interface:lib/interface[name="eth1"]/description json
do show mgmt datastore-contents running xpath /frr-interface:lib/interface[name="eth1"]/description json
mgmt commit check
mgmt commit apply
end
```

```vendors
junos:
  cmd: |
    configure exclusive
    # make the change, then check and apply it:
    commit check
    commit
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli/topics/topic-map/configure-command.html
sros:
  cmd: |
    edit-config exclusive
    # make the change, then check and apply it:
    validate
    commit
  doc: https://documentation.nokia.com/sr/23-7-2/books/7x50-shared/md-cli-user/edit-configuration.html
```

```text
{
  "frr-interface:description": "primary-to-r2"
}

(null)
```

The candidate holds the new description; running answers `(null)` because nothing is there yet. `mgmt commit check` prints nothing when the candidate is valid, and `mgmt commit apply` prints nothing when the commit succeeds. Now compare running and operational for `eth1`, and list the commits `mgmtd` has recorded:

```on:r1
show mgmt datastore-contents running xpath /frr-interface:lib/interface[name="eth1"]/description json
show mgmt get-data /frr-interface:lib/interface[name="eth1"] with-config
show mgmt commit-history
```
<!-- /only -->

```vendors
junos:
  cmd: show interfaces ge-0/0/0 terse
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-interfaces-terse.html
```

<!-- only: frr -->
```text
{
  "frr-interface:lib": {
    "interface": [
      {
        "name": "eth1",
        "vrf": "default",
        "description": "primary-to-r2",
        "state": {
          "if-index": 23395,
          "mtu": 1500,
          "mtu6": 1500,
          "speed": 10000,
          "metric": 0,
          "phy-address": "aa:c1:ab:1c:80:9d"
        },
        "frr-zebra:zebra": {
          "ipv4-addrs": [
            {
              "ip": "10.0.1.0",
              "prefix-length": 31
            }
          ],
          "state": {
            "up-count": 3,
            "down-count": 0,
            "zif-type": "zif-veth"
          }
        }
      }
    ]
  }
}
```

```text
Last 10 commit history:
Slot Commit-ID               Commit-Record-Time
   0 20261201194103604892873 2026-12-01T19:41:03,604892873
   1 20261201194008742561218 2026-12-01T19:40:08,742561218
```

<!-- /only -->
### What happened

<!-- only: srl -->
The `running` JSON contains only the leaves you configured: `name`, `description`, `admin-state`, and `subinterface`. The `state` JSON contains all of those **plus** `config false` operational leaves filled in by the router:
<!-- /only -->
<!-- only: frr -->
`show mgmt get-data` reads the **operational** datastore. `with-config` merges the applied configuration in, the way RFC 8342's operational datastore is meant to show both. (Without `with-config` you see state only.) That is why `description` is there: `with-config` merged in the description you just committed. The extra fields are all `config false`:
<!-- /only -->

<!-- only: srl -->
| Field in `state` JSON | Meaning |
<!-- /only -->
<!-- only: frr -->
| Field | Meaning |
<!-- /only -->
|---|---|
<!-- only: srl -->
| `oper-state` | Live link state (`"up"` or `"down"`), determined by hardware/veth carrier and admin state |
| `ifindex` | Internal numeric interface index assigned by the router |
| `mtu` | Active MTU (default `9232` bytes on SR Linux Ethernet ports) |
| `last-change` | Coordinated Universal Time (UTC) timestamp of the most recent `oper-state` transition |
| `statistics.in-packets` / `in-octets` | 64-bit packet and byte counters, encoded as JSON strings per RFC 7951 §6.1 so 64-bit precision is never lost |
| `subinterface[].ipv4.address[].origin` / `status` | Where the IPv4 prefix came from (`"static"`) and whether it is `"preferred"` for forwarding |
<!-- /only -->
<!-- only: frr -->
| `vrf` | The routing instance the interface belongs to (`default`) |
| `state.if-index` | The kernel's numeric interface index |
| `state.mtu` / `mtu6` | Active Maximum Transmission Unit (MTU) for IPv4 and IPv6 (this lab sets `1500`) |
| `state.speed` | Link speed in megabits per second, as the kernel reports it |
| `state.phy-address` | The interface's Media Access Control (MAC) address |
| `frr-zebra:zebra.state.up-count` / `down-count` | How many times zebra has seen the link come up and go down since it started. Starting the lab's containers already bounces each link a few times, so your counts will differ from the samples here |
| `frr-zebra:zebra.state.zif-type` | What kind of interface zebra thinks it is (`zif-veth`: a container virtual Ethernet pair) |
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
<details class="deeper"><summary>Going deeper: defaults, and why mtu shows in operational but not in running</summary>
<!-- /only -->

A YANG leaf can carry a `default` statement (RFC 7950 §7.6.1). When nobody configures the leaf, the
<!-- only: srl -->
server behaves as if it held the default, but `running` does not store it: running holds only what
someone set. That is why `mtu` is missing from your `running` JSON and present in `state` as
`9232`: state reports the value in use, wherever it came from.
<!-- /only -->
<!-- only: frr -->
daemon behaves as if it held the default, but `running` does not store it: running holds only what
someone set. The `mtu` you saw is a related case: it is a `config false` leaf under `state`, so it
never appears in `running`, while operational data reports the value in use (`1500`, the kernel's
value for this interface), wherever it came from. (Task 3 shows the opposite case: the static
route's `distance 1` appears in running although you never typed it, because it is one of the
route entry's list keys and the command fills in every key.)
<!-- /only -->

This matters to automation in two ways:

<!-- only: srl -->
- **Diffs.** Compare desired configuration with `running`, not with `state`; otherwise every
  default looks like drift. `auto-config-as-code` relies on this.
- **Explicit versus implicit.** A program that sets `mtu 9232` explicitly writes it into running.
  The forwarding result is the same, but a later change of the platform default no longer applies
  to that port. Teams usually decide once whether their intent files carry defaults or not.
<!-- /only -->
<!-- only: frr -->
- **Diffs.** Compare desired configuration with `running`, not with operational data; otherwise
  every default looks like drift. `auto-config-as-code-frr` relies on this.
- **Explicit versus implicit.** A program that sets a leaf to its default value writes it into
  running. The forwarding result is the same, but a later change of the default no longer applies.
  Teams usually decide once whether their intent files carry defaults or not.
<!-- /only -->

<!-- only: srl -->
The Network Configuration Protocol (NETCONF) and RESTCONF make the choice explicit with a "with-defaults" option (RFC 6243):
`report-all`, `trim`, `explicit` or `report-all-tagged` (RFC 6243 §3). gNMI has no such option; each server documents its behavior.
<!-- /only -->
<!-- only: frr -->
NETCONF and RESTCONF make the choice explicit with a "with-defaults" option (RFC 6243):
`report-all`, `trim`, `explicit` or `report-all-tagged` (RFC 6243 §3).
<!-- /only -->

</details>

<!-- only: srl -->
> **Think about it:** Why does `info from state` include the applied `admin-state` and `description` alongside `oper-state`, instead of keeping configuration and state in two completely disjoint trees?
<!-- /only -->
<!-- only: frr -->
Commit history lists one commit per transaction, newest first: slot 0 is your description, slot 1 is the startup configuration loaded when `r1` booted. Every `Commit-ID` is a timestamp; you will roll back to one in `auto-config-as-code-frr`.
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
You cannot write `state` leaves. Try it, and `mgmtd` refuses the edit by schema:
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
```on:r1
configure terminal file-lock
mgmt edit merge /frr-interface:lib/interface[name="eth1"] {"frr-interface:interface":[{"name":"eth1","state":{"mtu":9000}}]}
end
```

```text
% YANG error(s):
 Path: Data location "/frr-interface:interface[name='eth1']/state", line number 1.
 Error: Unexpected data state node "state" found.
 (for MESSAGE_EDIT_REQ, client vty-mgmtd-52)
```

> **Think about it:** Why does the operational datastore include the applied `ipv4-addrs` alongside `up-count`, instead of keeping configuration and state in two completely disjoint trees?

```quiz
question: "Which fields does show mgmt get-data with-config show for eth1 that running doesn't have?"
choices:
  - text: "config false state such as if-index, mtu, phy-address and zebra's up-count and down-count"
    correct: true
    why: "The operational datastore adds what the system measures to the applied configuration."
  - text: "description"
    why: "description is configuration, so it's in running too."
  - text: "Nothing; both show the same leaves"
    why: "running holds only configuration; operational adds state."
```

```quiz
question: "You try mgmt edit merge with state mtu 9000 on eth1. What does mgmtd do?"
choices:
  - text: "Refuses the edit by schema: state is config false and can't be written"
    correct: true
    why: "Unexpected data state node is libyang rejecting a write to operational data."
  - text: "Sets the MTU to 9000"
    why: "The writable MTU leaf is elsewhere; state is read-only."
  - text: "Stages it in the candidate for the next commit"
    why: "The schema check refuses it before it reaches the candidate."
```
<!-- /only -->

## Part 2 — Configuration versus operational state

### Why "commit succeeded" does not mean "it works"

<!-- only: srl -->
A common automation mistake is checking only whether a configuration push returned OK. Committing `admin-state enable` only updates `running` — it records what you *asked for*. Whether the link actually came up depends on the cable, the optics, and the router at the far end.
<!-- /only -->
<!-- only: frr -->
A common automation mistake is checking only whether a configuration push returned OK. Committing `no shutdown` only updates `running`: it records what you *asked for*. Whether the link actually came up depends on the cable, the optics, and the router at the far end.
<!-- /only -->

<!-- only: srl -->
That is why NMDA (RFC 8342 §5.3) keeps `running` and `operational` (`state`) separate. Right now, `r1` has `ethernet-1/2` disabled while `r2` already has `ethernet-1/2` enabled with `10.0.2.1/31`. Look at `r1`'s `state` datastore before touching it:
<!-- /only -->
<!-- only: frr -->
That is why NMDA (RFC 8342 §5.3) keeps `running` and `operational` separate. Right now, `r1` has `eth2` shut down while `r2` already has `eth2` up with `10.0.2.1/31`. Look at what the YANG operational data says about `r1`'s `eth2`:
<!-- /only -->

<!-- only: srl -->
```on:r1
info from state interface ethernet-1/2 | as json
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show mgmt get-data /frr-interface:lib/interface[name="eth2"]
```

```text
{
  "frr-interface:lib": {
    "interface": [
      {
        "name": "eth2",
        "vrf": "default",
        "state": {
          "if-index": 23397,
          "mtu": 1500,
          "mtu6": 1500,
          "speed": 10000,
          "metric": 0,
          "phy-address": "aa:c1:ab:4d:15:71"
        },
        "frr-zebra:zebra": {
          "state": {
            "up-count": 2,
            "down-count": 6,
            "zif-type": "zif-veth"
          }
        }
      }
    ]
  }
}
```

Something important is missing: there is no "is this link up right now?" leaf. FRR 10.4's YANG models describe interface state only as far as you see here. `up-count` and `down-count` tell you the link has bounced, not where it is now. This is a real limit of today's FRR models. Every model-driven tool runs into gaps like it, because a model only covers what someone has written into it. For the rest, FRR's own `show ... json` output (structured, but not YANG) fills in:

```on:r1
show interface eth2 json
```
<!-- /only -->

```vendors
junos:
  cmd: show interfaces ge-0/0/1 terse
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-interfaces-terse.html
```

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
```text
{
  "eth2":{
    "administrativeStatus":"down",
    "linkUps":2,
    "linkDowns":6,
    "lastLinkUp":"2026/12/01 19:40:08.57",
    "lastLinkDown":"2026/12/01 19:40:11.70",
    "vrfName":"default",
    ...
    "shutdownConfig":"Enabled by CLI",
    ...
    "flags":"<BROADCAST,MULTICAST>",
    ...
    "ipAddresses":[],
```
<!-- /only -->

Read those fields together:

<!-- only: srl -->
- `admin-state: "disable"` is the applied configuration from `running`.
- `oper-state: "down"` is the live operational truth, and `oper-down-reason: "port-admin-disabled"` tells an operator or script *why* it is down (as opposed to a lost signal or a missing transceiver).
- `in-discarded-packets` counts frames from `r2` that `r1` drops while the port is administratively disabled. `out-packets` stays `"0"` because `r1` transmits nothing.
- The counters are cumulative since the port came up, so your numbers will differ. One deploy showed `6` and `5`. Another, half a minute after start, showed `8` and `7` (5 broadcast and 3 multicast frames from `r2`).
<!-- /only -->
<!-- only: frr -->
- `shutdownConfig: "Enabled by CLI"` is the configuration from `running` (`"enabled": false`).
- `administrativeStatus: "down"` is the result: zebra has taken the interface down in the kernel. The kernel `flags` have no `UP`, and there is no `operationalStatus` at all while the port is administratively down.
- `linkUps` / `linkDowns` are the same counters as the YANG `up-count` / `down-count`.
<!-- /only -->

<details class="deeper"><summary>Going deeper: how oper-state is decided, and the standard's richer states</summary>

An interface is operationally up only when every layer under it agrees: the port is
<!-- only: srl -->
administratively enabled, the transceiver is present and its laser on, the far end's signal arrives
(carrier), and, for a subinterface, its parent port is up. SR Linux reduces this to `oper-state`
`up` or `down` plus `oper-down-reason`, and stamps `last-change` each time the value flips. A
script that sees `down` reads the reason before deciding whether it caused the problem or must call
someone to replace an optic.
<!-- /only -->
<!-- only: frr -->
administratively enabled, the transceiver is present and its laser on, and the far end's signal
arrives (carrier). On Linux, zebra learns all of this from the kernel over Netlink: the `UP` flag
is the admin state that `shutdown` clears, and `LOWER_UP` is carrier. `operationalStatus` in
`show interface ... json` is zebra's summary of the two.
<!-- /only -->

<!-- only: srl -->
The IETF interface model (RFC 8343, which carries over the older Interfaces Management Information Base (MIB), RFC 2863) has more
values for `oper-status`: `up`, `down`, `testing`, `unknown`, `dormant` (waiting for an external
event), `not-present` (hardware missing) and `lower-layer-down` (a subinterface whose port is down).
OpenConfig uses the same list. A multi-vendor tool must map each vendor's states to one vocabulary.
<!-- /only -->
<!-- only: frr -->
The IETF interface model (RFC 8343, which carries over the older Interfaces Management Information
Base (MIB), RFC 2863) defines `oper-status` with more values: `up`, `down`, `testing`, `unknown`,
`dormant` (waiting for an external event), `not-present` (hardware missing) and `lower-layer-down`
(a subinterface whose port is down). OpenConfig uses the same list. FRR's `frr-interface` model has
no such leaf yet, which is the gap this Part shows; a tool that wants one vocabulary across
vendors must map each source onto that list.
<!-- /only -->

<!-- only: srl -->
On this lab's containers, links are virtual Ethernet (veth) pairs with no laser, and `r2`
reports `oper-state: up` while `r1`'s port is disabled (see Implementation notes). On real optics,
`r2` would go down too, with a reason that points at loss of signal.
<!-- /only -->
<!-- only: frr -->
On this lab's containers, links are virtual Ethernet (veth) pairs. They have no laser, but the
effect is the same: when zebra takes `r1 eth2` down, the kernel turns carrier off on both ends of
the pair (`veth_close()` in `drivers/net/veth.c`), so `r2 eth2` loses `LOWER_UP` until `r1` brings
its end up again, as a far-end port on real optics would.
<!-- /only -->

</details>

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
```show
title: Enabling the backup link aligns running intent with live state
text: "Simulated. r1 holds eth2 shut down until Task 2 commits no shutdown and an address."
start:
  links: {r1:eth2: down}
  ports:
    r1:eth2: {text: "enabled: false", tone: bad}
    r2:eth2: {text: "10.0.2.1/31", tone: warn}
tables:
  "r1: eth2":
    columns: [field, value]
    rows:
      - ["running: enabled", "false"]
      - ["administrativeStatus", down]
      - ["operationalStatus", "(absent)"]
simulate:
  - caption: "r1 commits no shutdown, description backup-to-r2 and 10.0.2.0/31 in one transaction."
    ports: {r1:eth2: {text: "enabled: true", tone: info}}
    tables:
      "r1: eth2":
        set:
          - ["running: enabled", "true"]
  - caption: "zebra brings eth2 up in the kernel. Internet Control Message Protocol (ICMP) pings to 10.0.2.1 now succeed."
    links: {r1:eth2: up}
    send:
      - {from: r1, to: r2, label: "ICMP echo 10.0.2.1", color: "#e8590c"}
      - {from: r2, to: r1, label: "ICMP reply 10.0.2.0", color: "#c2255c", at: 0.7}
    ports:
      r1:eth2: {text: "oper: up", tone: ok}
      r2:eth2: {text: "oper: up", tone: ok}
    tables:
      "r1: eth2":
        set:
          - ["administrativeStatus", up]
          - ["operationalStatus", up]
```
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
```show
title: The backup port before and after Task 2
text: "What r1 printed for its backup port eth2 before and after the Task 2 commit."
simplifies: "Three fields of show interface eth2 json and the ping's summary; the rest of the JSON is left out."
scene:
  type: table
  from: "auto-yang-frr run (Dec 21), FRR 10.4.1: show interface eth2 json and a ping on r1"
tables:
  "r1: show interface eth2 json":
    columns: [field, value]
    rows:
      - [administrativeStatus, down]
      - [shutdownConfig, Enabled by CLI]
      - [operationalStatus, "(not in the output)"]
      - [ping 10.0.2.1, Network unreachable]
simulate:
  - caption: "Before Task 2 the port is shut down in the configuration (shutdownConfig: Enabled by CLI), so zebra reports it administratively down and prints no operational status. A ping can't even leave: eth2 has no address yet."
    mark: {"r1: show interface eth2 json": {administrativeStatus: warn, shutdownConfig: warn, ping 10.0.2.1: bad}}
  - caption: "Task 2 commits no shutdown, the description and the address 10.0.2.0/31 in one transaction (mgmt commit apply). The shutdown setting is now off."
    tables: {"r1: show interface eth2 json": {set: [[shutdownConfig, Disabled by CLI]]}}
    mark: {"r1: show interface eth2 json": {shutdownConfig: ok}}
  - caption: "zebra sets the port up, and the far end has carrier, so the configured status and the live status both say up."
    tables: {"r1: show interface eth2 json": {set: [[administrativeStatus, up], [operationalStatus, up]]}}
    mark: {"r1: show interface eth2 json": {administrativeStatus: ok, operationalStatus: ok}}
  - caption: "The address made a connected route to 10.0.2.0/31, so a ping reaches r2: 3 packets sent, 3 received."
    tables: {"r1: show interface eth2 json": {set: [[ping 10.0.2.1, 3 of 3 replies]]}}
    mark: {"r1: show interface eth2 json": {ping 10.0.2.1: ok}}
```
<!-- /only -->

<!-- only: srl -->
**Predict:** After you enable `ethernet-1/2` and assign `10.0.2.0/31` on `r1`, if you forget to bind `ethernet-1/2.0` to `network-instance default`, what will `oper-state` of `ethernet-1/2` show, and will a ping to `10.0.2.1` succeed?
<!-- /only -->
<!-- only: frr -->
**Predict:** After you commit `no shutdown` on `eth2` but *forget* the IP address, what will `operationalStatus` show, and will a ping to `10.0.2.1` succeed?
<!-- /only -->

<!-- only: srl -->
**Task 2.** On `r1`, enable `ethernet-1/2`, set its description to `backup-to-r2`, configure `subinterface 0` with IPv4 address `10.0.2.0/31`, and bind `ethernet-1/2.0` to `network-instance default`.
<!-- /only -->
<!-- only: frr -->
**Task 2.** On `r1`, in one transaction, enable `eth2`, set its description to `backup-to-r2`, and give it IPv4 address `10.0.2.0/31`.
<!-- /only -->

<!-- only: srl -->
```on:r1
enter candidate
set / interface ethernet-1/2 admin-state enable
set / interface ethernet-1/2 description backup-to-r2
set / interface ethernet-1/2 subinterface 0 ipv4 admin-state enable
set / interface ethernet-1/2 subinterface 0 ipv4 address 10.0.2.0/31
set / network-instance default interface ethernet-1/2.0
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r1
configure terminal file-lock
interface eth2
 description backup-to-r2
 ip address 10.0.2.0/31
 no shutdown
exit
mgmt commit apply
end
```
<!-- /only -->

Inspect the live state on `r1` and run **Ping r2 backup link (10.0.2.1)** from **Tests** (or ping from `r1`'s shell):

<!-- only: srl -->
```on:r1
info from state interface ethernet-1/2 | as json
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show interface eth2 json
```
<!-- /only -->

<!-- only: srl -->
```bash on:r1
ip netns exec srbase-default ping -c3 -W1 10.0.2.1
```
<!-- /only -->
<!-- only: frr -->
```bash on:r1
ping -c3 -W1 10.0.2.1
```

```text
{
  "eth2":{
    "administrativeStatus":"up",
    "operationalStatus":"up",
    "linkDetection":true,
    "linkUps":3,
    "linkDowns":7,
```
<!-- /only -->

### What happened

<!-- only: srl -->
Once `r1` committed `admin-state enable`, its `oper-state` flipped from `down` to `up`, and `oper-down-reason` disappeared from its `state` datastore. (On this container `veth` link, `r2` already reported `oper-state: up`; Implementation notes explain how physical optics differ.)
<!-- /only -->
<!-- only: frr -->
Once `r1` committed `no shutdown`, the `enabled` leaf in running became `true`, and zebra set the kernel interface up. `operationalStatus: "up"` appears because the far end (`r2`) is up and the virtual cable has carrier. `linkUps` went up by one (from `2` to `3` in our runs; the starting counts vary per deploy). The address `10.0.2.0/31` added a connected route, so Internet Control Message Protocol (ICMP) pings to `10.0.2.1` now succeed.
<!-- /only -->

<!-- only: srl -->
Binding `ethernet-1/2.0` into `network-instance default` programmed the subinterface and its connected route `10.0.2.0/31` into the `srbase-default` routing table. That is why Internet Control Message Protocol (ICMP) pings to `10.0.2.1` now succeed. `r1`'s Address Resolution Protocol (ARP) neighbor entry for `10.0.2.1` also appears, under `subinterface[0].ipv4.arp.neighbor`.
<!-- /only -->
<!-- only: frr -->
Notice the automation pattern: you write to `running` (`enabled`, `ipv4-addrs`), and you verify against live state (operational status, routes, counters). Without the address, the interface would still be `up`, but the ping would fail with `Network unreachable`: a correct commit, a working link, and still no service.
<!-- /only -->

<!-- only: srl -->
Notice the automation pattern: you write to `running` (`admin-state`, `address`, `network-instance`), and you verify against `state` (`oper-state`, route table, counters). Without the `network-instance` binding, `ethernet-1/2` would still report `oper-state: up`, but pings in `srbase-default` would fail with network unreachable.
<!-- /only -->
<!-- only: frr -->
> **Think about it:** FRR's YANG model has no oper-status leaf yet. A monitoring tool written against the model can still tell an outage from `down-count`. What can't it tell, and why does that matter at 3 a.m.?
<!-- /only -->

<!-- only: srl -->
> **Think about it:** On SR Linux, a subinterface exists under `/interface` before it is attached to any `/network-instance`. Why did the YANG designers split interface definition from routing-instance membership instead of putting IP addresses directly inside `network-instance`?
<!-- /only -->
<!-- only: frr -->
```quiz
question: "You commit no shutdown on eth2 but forget the address. What do you see?"
choices:
  - text: "operationalStatus up, but a ping to 10.0.2.1 fails with Network unreachable"
    correct: true
    why: "A correct commit and a working link still give no service without an address and connected route."
  - text: "operationalStatus down"
    why: "The link has carrier because r2's end is up."
  - text: "The commit is rejected"
    why: "An interface without an address is valid configuration."
```
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Why did linkUps go from 2 to 3 after the commit?"
choices:
  - text: "zebra counts every time it sees the link come up, and enabling eth2 brought it up once more"
    correct: true
    why: "Counters like this are operational state, updated by the daemon."
  - text: "Each commit increments it"
    why: "It counts link transitions, not commits."
  - text: "r2 restarted"
    why: "The change was on r1's side; r1 brought eth2 up."
```
<!-- /only -->

## Part 3 — Datastores, validation, and atomic transactions

### Why all-or-nothing commits prevent half-broken routers

When a script pushes five CLI commands one by one without a candidate datastore, commands 1–4 take effect immediately even if command 5 is invalid. The router is left in an untested intermediate state that no engineer ever designed.

<!-- only: srl -->
A candidate datastore (RFC 8342 §5.1.2), paired with YANG validation (RFC 7950 §9.9 `leafref`, §7.5.3 `must`), turns a multi-path edit into an **atomic transaction**. You get four tools:
<!-- /only -->
<!-- only: frr -->
A candidate datastore (RFC 8342 §5.1.2), paired with YANG validation, turns a multi-path edit into an **atomic transaction**. You get four tools:
<!-- /only -->

| Command | What it does |
|---|---|
<!-- only: srl -->
| `diff` | shows the exact changes staged in the candidate |
| `commit validate` | dry-runs every schema and reference check, applies nothing |
| `discard now` | throws the draft away |
| `commit now` | validates, then applies everything together |
<!-- /only -->
<!-- only: frr -->
| `show mgmt datastore-contents candidate` | shows the exact changes staged in the candidate |
| `mgmt commit check` | dry-runs the commit, applies nothing |
| `mgmt commit abort` | throws the draft away |
| `mgmt commit apply` | validates, then applies everything together |
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
`mgmtd` also accepts a whole subtree as JSON with `mgmt edit`. Its verbs are the standard ones of NETCONF and of the gRPC Network Management Interface (gNMI): `merge` (add to what's there), `replace` (make the subtree exactly this), `create`, `delete` and `remove`. Add `lock` and `commit` to the line and it locks, edits and commits in one go.
<!-- /only -->

<!-- only: srl -->
### What if you commit a broken reference?
<!-- /only -->
<!-- only: frr -->
```show
title: Validation rejects a broken edit without touching running
text: "Simulated. A multi-path edit with one out-of-range value is refused as a whole; a valid two-daemon transaction commits atomically."
tables:
  "r1: datastores":
    columns: [datastore, lo0, "static routes"]
    rows:
      - [running, "(absent)", "(none)"]
      - [candidate, "(absent)", "(none)"]
simulate:
  - caption: "What-if test: one edit carries a valid description for lo0 and the prefix length /33."
    ports: {r1:eth1: {text: "invalid edit", tone: bad}}
  - caption: "The range check fails. mgmtd refuses the whole edit: not even the description enters the candidate. Running is untouched."
    ports: {r1:eth1: {text: "rejected · safe", tone: warn}}
  - caption: "Task 3 stages lo0 (zebra) and a static route (staticd) together. mgmt commit apply hands both to their daemons in one transaction."
    ports: {r1:eth2: {text: "lo0 + route committed", tone: ok}}
    tables:
      "r1: datastores":
        set:
          - [running, "10.255.10.1/32", "10.255.0.2/32 via 10.0.2.1"]
          - [candidate, "10.255.10.1/32", "10.255.0.2/32 via 10.0.2.1"]
```
<!-- /only -->

<!-- only: srl -->
Try it yourself on `r1`. Stage a valid description change on `lo0` *and* a broken reference to a subinterface that does not exist (`ethernet-1/9.0`), inspect `diff`, run `commit validate`, and then `discard now`:
<!-- /only -->
<!-- only: frr -->
### What if you push a broken edit?
<!-- /only -->

<!-- only: srl -->
```on:r1
enter candidate
set / interface lo0 description will-not-commit
set / network-instance default interface ethernet-1/9.0
diff
commit validate
discard now
```
<!-- /only -->
<!-- only: frr -->
Try it yourself on `r1`. Send one edit that sets a valid description on `lo0` *and* the impossible IPv4 prefix length `33`, then look at the candidate:
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
```on:r1
configure terminal file-lock
mgmt edit merge /frr-interface:lib {"frr-interface:lib":{"interface":[{"name":"lo0","description":"will-not-commit","frr-zebra:zebra":{"ipv4-addrs":[{"ip":"10.255.10.1","prefix-length":33}]}}]}}
do show mgmt datastore-contents candidate xpath /frr-interface:lib/interface[name="lo0"] json
end
```
<!-- /only -->

<!-- only: srl -->
SR Linux prints the exact path that failed its `leafref` check:
<!-- /only -->
<!-- only: frr -->
`mgmtd` prints the exact path and rule that failed:
<!-- /only -->

<!-- only: srl -->
```text
Error in /network-instance[name=default]/interface[name=ethernet-1/9.0]:
    subinterface ethernet-1/9.0 not found
Error: Validate failed
```
<!-- /only -->
<!-- only: frr -->
```text
% YANG error(s):
 Path: Data location "/frr-interface:lib/interface[name='lo0']/frr-zebra:zebra/ipv4-addrs[ip='10.255.10.1']/prefix-length", line number 1.
 Error: Unsatisfied range - value "33" is out of the allowed range.
 (for MESSAGE_EDIT_REQ, client vty-mgmtd-52)
(null)
```
<!-- /only -->

<!-- only: srl -->
**Predict:** `commit validate` is only a dry run. Suppose you had typed `commit now` instead. Would the valid `lo0` description have reached `running`?
<!-- /only -->
<!-- only: frr -->
Look at the last line: the candidate answers `(null)` for `lo0`. The description `will-not-commit` was valid, yet it is not there. The edit was one unit, so one bad leaf sank all of it, and running was never involved. An address like `10.0.0.300` is refused the same way, by the `ipv4-address` pattern.
<!-- /only -->

<!-- only: srl -->
Check with `info from running interface lo0`: nothing was written to `running`. `commit now` runs the same validation first, so it would have failed the same way, for the transaction as a whole.
<!-- /only -->
<!-- only: frr -->
**Predict:** A broken edit never reaches the candidate. Now stage a *valid* CLI line instead. What will the candidate show for `lo0` before `mgmt commit abort`, and what after it?
<!-- /only -->

<!-- only: srl -->
**Task 3.** In a single candidate transaction on `r1`, create loopback `lo0` with `admin-state enable`, description `management-loopback`, `subinterface 0` carrying IPv4 `10.255.10.1/32`, and bind `lo0.0` into `network-instance default`. Review the `diff`, validate with `commit validate`, and commit with `commit now`.
<!-- /only -->
<!-- only: frr -->
Run it and compare the two reads of the candidate:
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
```on:r1
configure terminal file-lock
interface lo0
 description will-not-commit
exit
do show mgmt datastore-contents candidate xpath /frr-interface:lib/interface[name="lo0"] json
mgmt commit abort
do show mgmt datastore-contents candidate xpath /frr-interface:lib/interface[name="lo0"] json
end
```
<!-- /only -->

<!-- only: srl -->
Check the new loopback in `state` and its binding in `network-instance default`:
<!-- /only -->
<!-- only: frr -->
```vendors
junos:
  cmd: |
    # configuration mode: back to the last committed configuration
    show | compare
    rollback
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli/topics/topic-map/junos-configuration-managing.html
sros:
  cmd: |
    # MD-CLI candidate: drop the uncommitted changes
    compare
    discard
  doc: https://documentation.nokia.com/sr/23-7-2/books/7x50-shared/md-cli-user/edit-configuration.html
```
<!-- /only -->

<!-- only: srl -->
```on:r1
info from state interface lo0 | as json
info from state network-instance default interface lo0.0 | as json
```
<!-- /only -->
<!-- only: frr -->
```text
{
  "frr-interface:interface": [
    {
      "name": "lo0",
      "description": "will-not-commit"
    }
  ]
}

(null)
```

The valid line was staged. Had you left without committing, it would have waited in the shared candidate for the next commit, anyone's. `mgmt commit abort` threw the draft away, so the second read answers `(null)`.

**Task 3.** In a single transaction on `r1`, configure `lo0` with description `management-loopback`, IPv4 `10.255.10.1/32` and `no shutdown`, and add a static route to `r2`'s loopback `10.255.0.2/32` via `10.0.2.1`. Review the staged route, check, and commit.

```on:r1
configure terminal file-lock
interface lo0
 description management-loopback
 ip address 10.255.10.1/32
 no shutdown
exit
ip route 10.255.0.2/32 10.0.2.1
do show mgmt datastore-contents candidate xpath /frr-routing:routing json
mgmt commit check
mgmt commit apply
end
```

The staged route is a different module, owned by a different daemon:

```text
{
  "frr-routing:routing": {
    "control-plane-protocols": {
      "control-plane-protocol": [
        {
          "type": "frr-staticd:staticd",
          "name": "staticd",
          "vrf": "default",
          "frr-staticd:staticd": {
            "route-list": [
              {
                "prefix": "10.255.0.2/32",
                "src-prefix": "::/0",
                "afi-safi": "frr-routing:ipv4-unicast",
                "path-list": [
                  {
                    "table-id": 0,
                    "distance": 1,
                    "frr-nexthops": {
                      "nexthop": [
                        {
                          "nh-type": "ip4",
                          "vrf": "default",
                          "gateway": "10.0.2.1",
                          "interface": "(null)"
                        }
                      ]
                    }
                  }
                ]
              }
            ]
          }
        }
      ]
    }
  }
}
```

The one-line `ip route` command expands into a deep tree:

- a `route-list` entry, keyed by `prefix`, `src-prefix` and `afi-safi` (address family);
- a `path-list`, keyed by `table-id` and `distance`;
- a `nexthop` list.

Key values you never typed (`distance 1`, `table-id 0`) are filled in by the command, because every list entry needs all of its keys.

Check the result in running and in the routing table:

```on:r1
show mgmt datastore-contents running xpath /frr-interface:lib/interface[name="lo0"] json
show ip route 10.255.0.2/32
```
<!-- /only -->

```vendors
junos:
  cmd: show interfaces lo0 terse
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-interfaces-terse.html
```

<!-- only: srl -->
```text
{
  "name": "lo0.0",
  "oper-state": "up",
  "index": "5"
}
```
<!-- /only -->
<!-- only: frr -->
```text
{
  "frr-interface:interface": [
    {
      "name": "lo0",
      "description": "management-loopback",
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

Routing entry for 10.255.0.2/32
  Known via "static", distance 1, metric 0, best
  Last update 00:00:00 ago
  * 10.0.2.1, via eth2, weight 1
```
<!-- /only -->

<!-- only: srl -->
Read the `network-instance default` output line by line:

- `"name": "lo0.0"` is the `leafref` key that links back to `/interface[name=lo0]/subinterface[index=0]`.
- `"oper-state": "up"` confirms the routing instance brought the subinterface up.
- `"index"` is its internal interface index within `default`.
<!-- /only -->
<!-- only: frr -->
`"enabled": true` is your `no shutdown`; `Known via "static"` shows that `staticd`, a separate daemon, got its half of the same commit.
<!-- /only -->

### What happened

<!-- only: srl -->
In the "what if" experiment, SR Linux checked the YANG `leafref` on `/network-instance/interface/name` against `/interface/subinterface`. It found no `ethernet-1/9.0` and rejected the entire candidate. Even the syntactically valid `lo0` description was never applied to `running`.
<!-- /only -->
<!-- only: frr -->
In the "what if" experiment, `mgmtd` checked the incoming edit against the `frr-zebra` schema. It found a prefix length outside `0..32` and refused the whole edit. Even the valid `lo0` description never entered the candidate, and running was never touched.
<!-- /only -->

<!-- only: srl -->
In Task 3, both branches (`/interface[name=lo0]` and `/network-instance[name=default]/interface[name=lo0.0]`) existed together inside the candidate, so `commit validate` succeeded and `commit now` applied both atomically in a single transaction. That all-or-nothing commit is the foundation for the rollback and configuration-as-code workflows in `auto-config-as-code`.
<!-- /only -->
<!-- only: frr -->
In Task 3, the interface change (owned by `zebra`) and the static route (owned by `staticd`) sat together in the candidate. `mgmt commit check` validated them. `mgmt commit apply` sent each daemon its part and recorded one new entry in `show mgmt commit-history`. That single, recorded, all-or-nothing transaction is the foundation for rollback and configuration-as-code workflows in `auto-config-as-code-frr`.
<!-- /only -->

<!-- only: srl -->
#### What `r1` printed
<!-- /only -->
<!-- only: frr -->
<details class="deeper"><summary>Going deeper: what mgmtd does between commit apply and running</summary>
<!-- /only -->

<!-- only: srl -->
The "what if" experiment captured in this lab, sent as one block of six commands:
<!-- /only -->
<!-- only: frr -->
`mgmtd` sits between two kinds of client. **Front ends** (vtysh, or another management agent) send
edits and commit requests. **Back ends** (`zebra`, `staticd`) each register the parts of the tree
they own, the list `show mgmt yang-xpath-subscription` printed in Part 1. A commit is a small
transaction protocol between them:
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
1. **Diff.** `mgmtd` compares candidate with running and works out the changed nodes.
2. **Route.** It splits the change by owner: interface nodes to `zebra`, the static route to
   `staticd`.
3. **Prepare.** Each back end receives its part and validates it against what it knows (a
   daemon can refuse something the schema allows). Any refusal ends the transaction with nothing
   applied.
4. **Apply.** When every back end has said yes, `mgmtd` tells each to apply, copies the candidate
   into running and writes one entry to the commit history.
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
`mgmt commit check` stops after step 3. A daemon that isn't running (such as `ripd` here) is not
asked; its configuration waits in running until it starts and asks `mgmtd` for it.
<!-- /only -->

</details>

<!-- only: srl -->
<details class="deeper"><summary>Going deeper: shared vs exclusive candidate datastores</summary>
<!-- /only -->
<!-- only: frr -->
<details class="deeper"><summary>Going deeper: shared candidate, locks, and implicit commits</summary>
<!-- /only -->

<!-- only: srl -->
SR Linux offers three kinds of candidate:
<!-- /only -->
<!-- only: frr -->
FRR has one shared candidate per router. `configure terminal file-lock` takes a lock on candidate and running for your session; anything else that needs those locks meanwhile is refused: a second locked session gets `Can't enter config; candidate datastore locked by another session`, and a `mgmt rollback` gets `Resource busy`.
<!-- /only -->

<!-- only: srl -->
- **Shared.** Plain `enter candidate` opens this one, which every session edits together, so a commit by anyone carries everyone's staged edits.
- **Private.** `enter candidate private` gives your session its own draft, built on a **baseline**: a copy of running taken when you entered. If someone else commits meanwhile, your baseline is stale (the prompt shows `!`); it is updated at your commit, and SR Linux warns or errors for each node where your change and theirs conflict. Only your own changes are committed.
- **Exclusive.** `enter candidate exclusive` takes a lock, so nobody else can change the configuration until you leave.
<!-- /only -->
<!-- only: frr -->
Plain `configure terminal` takes the lock for an instant per line and commits immediately, which is why each line shows up as its own entry in the commit history.
<!-- /only -->

<!-- only: srl -->
Automated tools almost always use a private candidate or an atomic gNMI `Set` Remote Procedure Call (RPC): SR Linux runs each Set in a private, exclusive candidate of its own, so a Set fails while another session holds an exclusive lock.
<!-- /only -->
<!-- only: frr -->
Automated tools almost always use a locked, explicit transaction, or a single `mgmt edit ... lock commit`, which locks, edits and commits in one step and leaves nothing half-staged behind.
<!-- /only -->

</details>

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
```quiz
question: "An edit carries a valid description and a /33 prefix. Is the description in the candidate?"
choices:
  - text: "No; mgmtd refused the whole edit, so nothing entered the candidate"
    correct: true
    why: "Validation is all or nothing for the edit."
  - text: "Yes; only the bad prefix was dropped"
    why: "Partial edits would defeat the transaction."
  - text: "Yes, but it won't commit"
    why: "It never reached the candidate at all."
```
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Task 3 changes an interface (zebra) and a static route (staticd). How many commits does the history record?"
choices:
  - text: "One; mgmtd sends each daemon its part inside a single transaction"
    correct: true
    why: "One commit across daemons is what makes rollback to it meaningful."
  - text: "Two, one per daemon"
    why: "mgmtd coordinates the daemons under one commit ID."
  - text: "None until the router restarts"
    why: "mgmt commit apply records it at once."
```
<!-- /only -->

## Implementation notes

<!-- only: srl -->
- **SR Linux vs RFC 8342 NMDA.** RFC 8342 defines four core datastores: `candidate`, `running`, `intended`, and `operational`. SR Linux exposes `candidate`, `running`, and `state` (its equivalent of `operational`, merging applied configuration with live state) plus `tools` for operational actions such as clearing counters.
- **SR Linux vs FRR.** FRR's `vtysh` applies each command as you type it by default (`configure terminal`). Since FRR 9 its `mgmtd` daemon keeps the configuration of the daemons it has converted (in FRR 10.4: `zebra`, `staticd`, `ripd` and `ripngd`) in YANG candidate and running datastores, with `mgmt commit check` and `mgmt commit apply` and a locked mode (`configure terminal file-lock`); Border Gateway Protocol (BGP) and Open Shortest Path First (OSPF) are still configured the classic way. FRR has no gNMI server, no `commit confirmed` and no named checkpoints, which is why this module's gNMI labs run on SR Linux. `auto-yang-frr` is this lab on FRR.
- **Container veth links vs physical optics.** On real hardware, disabling a port turns off the laser (`tx-laser: false`) and drops carrier on the far end too. On a container virtual Ethernet (`veth`) pair, `r1`'s `admin-state: disable` sets `r1`'s own `oper-state` to `down` (`oper-down-reason: port-admin-disabled`) and discards incoming frames (`in-discarded-packets`), while `r2`'s `oper-state` remains `up`.
- **Native vs OpenConfig YANG.** SR Linux ships native Nokia YANG models (`srl_nokia-*`) that cover the whole operating system; the CLI is generated from them. OpenConfig models are vendor-neutral schemas covering common features (interfaces, BGP, network instances); you will see the exact loaded YANG modules in `auto-gnmi`.
<!-- /only -->
<!-- only: frr -->
- **What `mgmtd` manages in FRR 10.4.** `mgmtd` owns the configuration of `zebra` (interfaces, addresses, route maps, filters) and `staticd` (static routes), plus `ripd`/`ripngd` when they run. Border Gateway Protocol (BGP), Open Shortest Path First (OSPF) and Intermediate System to Intermediate System (IS-IS) still use their older per-daemon configuration path; their commands work as usual but are not part of the `mgmtd` datastores yet. `show mgmt backend-yang-xpath-registry` lists who owns what.
- **FRR vs RFC 8342 NMDA.** RFC 8342 defines `candidate`, `running`, `intended` and `operational`. FRR exposes `candidate`, `running` and `operational` (`show mgmt datastore all`); intended equals running.
- **Validation timing.** FRR validates each edit as it enters the candidate, so a bad edit is refused at once. Nokia SR Linux and most NETCONF servers check `leafref` and `must` rules at commit (`commit validate`). Either way nothing invalid reaches running.
- **Thin interface state.** FRR 10.4's interface model has `if-index`, `mtu`, `speed`, `phy-address` and up/down counters, but no oper-status leaf. The workbook reads current link status from `show interface ... json`.
- **One interface at a time.** In this lab, `show mgmt get-data` on the whole interface list, or on `lo0`'s `frr-zebra:zebra` branch, returns `{}`; the per-interface paths for `eth1`/`eth2` and `lo0`'s `state` container work. `lo0` here is a Linux dummy interface, created by the lab, and FRR 10.4.1's operational walk gives up on it. Ask for one interface at a time.
- **Container veth links vs physical optics.** On real hardware, `shutdown` turns off the laser and drops carrier at the far end too. A container virtual Ethernet (`veth`) pair behaves the same way: when one end goes down, the kernel turns carrier off on both ends (`veth_close()` in `drivers/net/veth.c`), so `r2`'s `eth2` stays administratively up but has no carrier until `r1`'s end is up.
- **FRR's YANG tree view.** FRR can print a module in RFC 8340 tree format (`show yang module ... tree`), but in 10.4 vtysh does not pass that command on to a daemon, so the workbook reads the schema from `/usr/share/yang/` instead.
<!-- /only -->

## Summary

<!-- only: srl -->
- You read the YANG tree behind the command line. Every command, every line of output and every JSON
  object comes from the same tree, so a program can use the paths a person types.
- You compared running with state on the backup link. Running held what you asked for, and state
  added what only the router can fill in, such as the reason the port was down.
<!-- /only -->
<!-- only: frr -->
- You read the YANG tree behind FRR's command line. In the daemons that FRR has converted, a typed
  command becomes an edit of a path in that tree, and the configuration is printed back from it.
- You compared running with operational data on the backup link. Running held what you asked for,
  and operational data added what only the router can fill in.
- A model covers only what someone has written into it. FRR's models have no leaf for current link
  status, so you read that from FRR's own JSON output.
<!-- /only -->
- A commit that succeeds proves the configuration was accepted. You proved the backup link worked by
<!-- only: srl -->
  reading its operational state and sending a ping.
- An interface can be up and still carry no routed traffic. Its subinterface must also be bound to a
  network instance.
- One candidate with a valid description and a reference to a missing subinterface failed validation
  as a whole, and running never changed.
- You created a loopback and bound it to its network instance in one transaction, although the two
  sit in different branches of the tree.
- A shared candidate carries everyone's staged edits into the next commit. A private or exclusive
  candidate keeps your change separate.
<!-- /only -->
<!-- only: frr -->
  reading its live status and sending a ping.
- One edit with a valid description and an impossible prefix length was refused as a unit, and
  running never changed.
- You configured a loopback and a static route in one transaction, although two different daemons
  own them.
- FRR has one shared candidate per router. A locked session, or an edit that locks and commits in
  one step, keeps other people's changes out of your commit.
<!-- /only -->

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Data model | Gives every setting and counter a fixed name, a fixed type and a fixed place in a tree | Why screen-scraping breaks |
| Module | One part of a schema, with its own unique namespace | YANG 1.1: containers, lists, keys, leaves, and constraints |
| List and key | A table of entries, each named uniquely by one or more key leaves | YANG 1.1: containers, lists, keys, leaves, and constraints |
| Config flag | Marks a node as writable configuration or read-only state | YANG 1.1: containers, lists, keys, leaves, and constraints |
| Path | The unambiguous route from the root to one value, with each list entry picked by its key | YANG 1.1: containers, lists, keys, leaves, and constraints |
<!-- only: frr -->
| Augmentation | One module adds nodes to another module's tree | YANG 1.1: containers, lists, keys, leaves, and constraints |
<!-- /only -->
| Leafref | A leaf whose value must point to an entry that exists elsewhere in the tree | YANG 1.1: containers, lists, keys, leaves, and constraints |
| Candidate | A draft where changes are staged without affecting forwarding | NMDA datastores and atomic transactions |
| Running | The active configuration the router has accepted | NMDA datastores and atomic transactions |
<!-- only: srl -->
| State | SR Linux's operational datastore: applied configuration together with live state | NMDA datastores and atomic transactions |
<!-- /only -->
<!-- only: frr -->
| Operational | A read-only tree of live state: link status, counters, learned neighbors and routes | NMDA datastores and atomic transactions |
<!-- /only -->
| Atomic transaction | Either every change takes effect together or none does | NMDA datastores and atomic transactions |
<!-- only: srl -->
| Validation dry run | Runs every schema and reference check on the candidate and applies nothing | Why all-or-nothing commits prevent half-broken routers |
<!-- /only -->
<!-- only: frr -->
| Implicit commit | Each typed line is written to the candidate and committed straight away | Two ways to configure FRR |
<!-- /only -->

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check auto-yang
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check auto-yang-frr
```
<!-- /only -->

## Further consideration

<!-- only: srl -->
1. A monitoring script reads `oper-state` from `info from state interface ethernet-1/1 | as json`. Why is that safer across software upgrades than parsing `show interface brief`?
2. An operator edits a router in `candidate shared` mode while an automation job commits a different change. What can go wrong, and how do private candidates or locks prevent it?
3. YANG `leafref` and `must` catch structural errors (missing interfaces, bad types) at commit time, but they cannot catch every network error. Give two examples of a configuration that passes `commit validate` yet still causes an outage.
<!-- /only -->
<!-- only: frr -->
1. A monitoring script reads `description` and `ipv4-addrs` from `show mgmt datastore-contents running ... json`. Why is that safer across software upgrades than parsing `show running-config`?
2. An operator leaves a staged, uncommitted change in FRR's shared candidate and logs off. An hour later an automation job commits its own change. What goes into running, and how would a lock or `mgmt edit ... lock commit` have prevented the surprise?
3. YANG types and `must` rules catch structural errors at edit time, but they cannot catch every network error. Give two examples of a configuration that passes `mgmt commit check` yet still causes an outage. (Task 3's static route is one candidate: what if `10.0.2.1` were the wrong next hop?)
<!-- /only -->
4. Why does RFC 8342 keep `intended` separate from `operational` even when no templates are used? Think about a line card that is configured before it is physically plugged in.

## Reference

<!-- only: srl -->
- [RFC 7950 §7.5–7.8, §7.5.3, §7.6.1, §7.21.1, §7.21.5, §9.9](https://www.rfc-editor.org/rfc/rfc7950.html): YANG 1.1 `container`, `leaf`, `leaf-list`, `list` and its `key` (§7.8, also the Concepts fold), `must`, `config`, `when`, leaf defaults and `leafref` definitions (Concepts, Parts 1–3).
- [RFC 7951 §4, §5.4, §6.1, §6.3, §6.4 and §6.9](https://www.rfc-editor.org/rfc/rfc7951.html): JSON encoding of 64-bit integer leaves as strings (§6.1, Concepts and Part 1); module-qualified member names, lists as arrays, booleans, enumerations, `empty` as `[null]` (Concepts fold).
<!-- /only -->
<!-- only: frr -->
- [RFC 7950](https://www.rfc-editor.org/rfc/rfc7950.html): YANG 1.1 `container`, `leaf`, `leaf-list`, `list` and its `key` (§7.8, also the Concepts fold), `augment`, `must`, `config`, `when`, and `leafref` definitions (Concepts, Parts 1–3); leaf defaults (§7.6.1, Part 1).
- [RFC 7951 §4, §5.4, §6.1, §6.3, §6.4 and §6.9](https://www.rfc-editor.org/rfc/rfc7951.html): JSON encoding of 64-bit integer leaves as strings (§6.1, Concepts); module-qualified member names, lists as arrays, booleans, enumerations, `empty` as `[null]` (Concepts fold).
- Live output from this lab (FRR 10.4, two deploys, Dec 2026): `up-count`/`down-count` and `linkUps`/`linkDowns` started at different values in each deploy (eth2: 2/6 and 2/3) and each rose by one after Task 2.
<!-- /only -->
- [RFC 8343 §5](https://www.rfc-editor.org/rfc/rfc8343.html#section-5): `oper-status` values of the IETF interface model (Part 2).
- [RFC 6243 §3](https://www.rfc-editor.org/rfc/rfc6243.html#section-3): with-defaults retrieval modes (Part 1).
<!-- only: srl -->
- [OpenConfig interfaces model, `oper-status`](https://github.com/openconfig/public/blob/master/release/models/interfaces/openconfig-interfaces.yang): the same seven operational states as RFC 8343 (Part 2).
- [Nokia SR Linux 25.10 Configuration Basics: Configuration management](https://documentation.nokia.com/srlinux/25-10/books/config-basics/configuration-management.html): shared, private and exclusive candidates, baseline and the stale-baseline `!` in the prompt, `commit validate`, `commit now` (Parts 1–3).
- [Nokia SR Linux 25.7 System Management: gNMI](https://documentation.nokia.com/srlinux/25-7/books/system-mgmt/gnmi.html): each Set runs in a private exclusive candidate `gnmirpc-<n>` and fails while another exclusive session is active (Part 3).
- [Nokia SR Linux 21.11 data model reference: system](https://documentation.nokia.com/srlinux/21-11/Data_Model_Reference/srl_nokia-system.html): commit records with user, type, status and time (Part 3).
- [SR Linux data center fabric blueprint: Fabric management (community guide, not Nokia documentation)](https://jerrodgerth.github.io/dc-blueprint/mgmt/mgmt-cli): YANG validation, then application validation, at commit (Part 3).
- [FRR mgmtd documentation](https://docs.frrouting.org/en/latest/mgmtd.html) and [FRR 9.0 release notes](https://github.com/FRRouting/frr/releases/tag/frr-9.0): `mgmt commit check/apply`, mgmtd introduced in 9.0; [mgmtd/mgmt_be_adapter.c (FRR 10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/mgmtd/mgmt_be_adapter.c): back ends `zebra`, `ripd`, `ripngd`, `staticd` (Implementation notes).
<!-- /only -->
<!-- only: frr -->
- [OpenConfig interfaces model, `oper-status`](https://github.com/openconfig/public/blob/master/release/models/interfaces/openconfig-interfaces.yang): the same seven states as RFC 8343 (Part 2).
- [Linux 6.8 `drivers/net/veth.c`](https://github.com/torvalds/linux/blob/v6.8/drivers/net/veth.c): `veth_open()`/`veth_close()` set carrier on both ends of the pair (Part 2, Implementation notes).
- [FRR 10.4 `mgmtd/mgmt_be_adapter.c`](https://github.com/FRRouting/frr/blob/stable/10.4/mgmtd/mgmt_be_adapter.c): back ends `zebra`, `ripd`, `ripngd`, `staticd` and their subscribed paths; a back end that connects later is sent its part of running (Going deeper).
<!-- /only -->
- [RFC 8342 §5](https://www.rfc-editor.org/rfc/rfc8342.html#section-5): Network Management Datastore Architecture (`candidate`, `running`, `intended`, `operational`) (Concepts, Parts 2–3).
<!-- only: srl -->
- [Nokia SR Linux Configuration Basics](https://documentation.nokia.com/srlinux/): candidate, running, and state datastores, `tree`, `info`, `diff`, `commit validate`, and `commit now` (Parts 1–3).
<!-- /only -->
<!-- only: frr -->
- [FRR MGMTd (Management Daemon)](https://docs.frrouting.org/en/latest/mgmtd.html): `configure terminal file-lock`, `mgmt commit check`, `mgmt commit apply`, `mgmt edit`, `mgmt rollback`, `show mgmt get-data`, `show mgmt datastore-contents`, `show mgmt commit-history`; validate then apply on every back end before running changes (Concepts, Parts 1–3, Going deeper).
<!-- /only -->
- [Learn SR Linux: SR Linux and YANG](https://learn.srlinux.dev/yang/) (Nokia's SR Linux learning site): SR Linux designed ground-up with YANG data modeling in a central role; every application has a YANG model for its configuration and state (Introduction).
- [FRR 9.0 release notes](https://github.com/FRRouting/frr/releases/tag/frr-9.0): `mgmtd` introduced (Introduction).
- J. Schoenwaelder, ["RFC 3535: Overview of the 2002 IAB Network Management Workshop"](https://www.rfc-editor.org/rfc/rfc3535.html), May 2003: §2.4 (the CLI troublesome as a programmatic interface because of parsing) and §3 (operators' requirement of a clear distinction between configuration and operational state) (Introduction).
- M. Bjorklund (Tail-f Systems), editor, ["RFC 6020: YANG"](https://www.rfc-editor.org/rfc/rfc6020.html), October 2010: §6 (C-like syntax chosen for readability) (Introduction).
- [RFC 8342 §2](https://www.rfc-editor.org/rfc/rfc8342.html#section-2), March 2018: the original datastore model required objects to be modeled twice; separate branches operationally complicated, hurting readability, their relationship not machine readable; objects defined once with instances in different datastores (Concepts: NMDA datastores).
<!-- only: frr -->
- [Packet Pushers, "Free Range Routing Project Forks Quagga"](https://packetpushers.net/free-range-routing-project-forks-quagga/), April 10, 2017: FRR formed by Quagga contributors including Cumulus Networks, 6WIND and BigSwitch Networks, frustrated by the pace of development (Concepts: two ways to configure FRR).
- [FRR, About](https://docs.frrouting.org/en/latest/about.html): a suite of daemons, each major protocol in its own daemon, talking to zebra; an error, crash or exploit in one generally not affecting the others (Concepts: two ways to configure FRR).
- [FRR MGMTd (Management Daemon)](https://docs.frrouting.org/en/latest/mgmtd.html), introduction: consolidation of management data in one entity, better control over validation, commit and rollback, YANG parsing and validation offloaded from the daemons (Concepts: two ways to configure FRR).
<!-- /only -->
