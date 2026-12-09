# YANG data models and NMDA datastores

A router knows thousands of facts: interface names, Internet Protocol (IP) addresses, routing tables, neighbor states, and packet counters. This lesson explains how a modern router organizes all of that into a single typed tree using Yet Another Next Generation (YANG), how it validates changes before touching live traffic, and how the Network Management Datastore Architecture (NMDA) keeps drafts, active configuration, and live operational state safely apart.

## The problem: text for humans versus data for programs

Imagine managing a warehouse by calling someone on the phone, asking them to read a clipboard aloud, and transcribing their voice into a spreadsheet. It works until they change the order they read the columns, abbreviate a label, or mishear a number.

That is what Command-Line Interface (CLI) screen-scraping does. Every router vendor prints slightly different tables, wraps long interface names across two lines, and tweaks column headings between software releases. Worse, typing twenty configuration lines into a traditional router applies them one by one: if line fourteen fails because of a typo, lines one through thirteen are already live on the network, leaving the router in a half-configured state nobody ever intended.

Model-driven networking flips the design. Instead of writing a CLI first and bolting an Application Programming Interface (API) onto it later, the router's entire configuration and state are defined by a formal **data model** — a machine-readable contract describing every setting, every counter, its exact data type, and the rules connecting them. Both humans (via the CLI) and programs (via network APIs) interact with that same tree.

```quiz
question: "What does model-driven networking change compared with a CLI-first router?"
choices:
  - text: "Configuration and state are defined first as a typed data model, and both the CLI and programs use that same tree"
    correct: true
    why: "The API isn't bolted on; the model is the source and the CLI is one view of it."
  - text: "The CLI is removed"
    why: "Humans still use a CLI; it just sits on top of the model."
  - text: "Programs read the CLI's text more carefully"
    why: "That is screen-scraping, the problem being solved."
```

## Inside a YANG 1.1 tree

YANG 1.1, standardized in Request for Comments (RFC) 7950, is the schema language network operating systems use to define that tree. A YANG **module** (for example, `srl_nokia-interfaces` or `openconfig-interfaces`) owns a **namespace** — a unique identifier that prevents two modules from colliding if both define a branch with the same name.

Every node in a YANG tree is one of five structural building blocks:

- **Container** (RFC 7950 §7.5): a folder that groups related nodes and holds no value of its own. For example, `ipv4` groups an interface's IP version 4 (IPv4) settings, and `statistics` groups its packet counters.
- **List** (RFC 7950 §7.8): a table of repeating entries of the same shape, such as `interface` or `address`. Every configurable list requires a **key** (RFC 7950 §7.8.2): one or more leaves whose values uniquely identify each row, such as `name` (`ethernet-1/1`) or `ip-prefix` (`10.0.1.0/31`).
- **Leaf** (RFC 7950 §7.6): a single named value at the tip of a branch, carrying a strict type — an integer within a range, a string, a boolean, an IP prefix, or an enumeration such as `enable` or `disable`.
- **Leaf-list** (RFC 7950 §7.7): an ordered or unordered array of simple values of one type, with no child containers — for example, a list of enabled services (`[ gnmi ]`) or physical group member names.
- **Config flag** (RFC 7950 §7.21.1): every node is either `config true` (configuration you can write) or `config false` (operational state populated by the router itself). If a parent container is `config false`, every child beneath it is automatically read-only.

```mermaid
flowchart TD
  R["/ (root)"] --> IF["interface [list, key: name]"]
  IF --> E1["ethernet-1/1"]
  E1 --> AS["admin-state: enable (config true)"]
  E1 --> OS["oper-state: up (config false)"]
  E1 --> SUB["subinterface [list, key: index]"]
  SUB --> S0["0"]
  S0 --> IP4["ipv4 (container)"]
  IP4 --> ADDR["address [list, key: ip-prefix]"]
  ADDR --> P1["10.0.1.0/31"]
```

### Worked example: reading a YANG path

Every value in the tree has an unambiguous **path** from the root, written with `/` separating nodes and `[key=value]` brackets selecting one entry from each list:

`/interface[name=ethernet-1/1]/subinterface[index=0]/ipv4/address[ip-prefix=10.0.1.0/31]`

Read it from left to right like directions in a filing cabinet:

| Segment | YANG node kind | What it selects |
|---|---|---|
| `interface[name=ethernet-1/1]` | list + key `name` | the entry for port `ethernet-1/1` |
| `subinterface[index=0]` | list + key `index` | logical subinterface `0` on that port |
| `ipv4` | container | the IPv4 settings branch |
| `address[ip-prefix=10.0.1.0/31]` | list + key `ip-prefix` | the specific IPv4 prefix entry `10.0.1.0/31` |

Because the path names the exact key at every list level, two programs pointing at `/interface[name=ethernet-1/1]/description` always refer to the exact same leaf, regardless of how the CLI chooses to format or indent its display.

<details class="deeper"><summary>Going deeper: how the tree is written as JSON (RFC 7951)</summary>

A program never sees the tree as a drawing; it sees it encoded. The common encoding is JavaScript Object Notation (JSON)
as defined by RFC 7951, which gNMI calls `JSON_IETF`. Its rules, each with the problem it solves:

- **A container becomes an object**, a **list becomes an array of objects** (each with its key
  leaves inside), and a **leaf-list becomes an array of values**.
- **Names are qualified by module when they cross a module boundary.** The top-level node is
  written `"srl_nokia-interfaces:interface"`; its children from the same module are not prefixed.
  A node added by another module (an augment) carries that module's name again. This is how two
  modules can both define `interface` without colliding.
- **64-bit integers and `decimal64` are strings** (`"in-octets": "1834221"`), because JavaScript
  numbers lose precision above 2^53 and counters grow past that.
- **An `empty` leaf is `[null]`**, and an `identityref` is written `module:identity` (required when the identity comes from another module, allowed otherwise).

The interface from the diagram, encoded:

```json
{
  "srl_nokia-interfaces:interface": [
    {
      "name": "ethernet-1/1",
      "admin-state": "enable",
      "subinterface": [
        {
          "index": 0,
          "ipv4": { "address": [ { "ip-prefix": "10.0.1.0/31" } ] }
        }
      ]
    }
  ]
}
```

Compare it with the path `/interface[name=ethernet-1/1]/subinterface[index=0]/ipv4/address[...]`:
each `[key=value]` in the path is the key leaf inside one array element here.

</details>

```show
title: Walking a path down the tree
text: The worked example's path, one segment at a time.
simplifies: Only the branch the path follows is drawn.
stage:
  nodes:
    root: {at: [100, 200], kind: switch, label: /}
    intf: {at: [300, 200], kind: switch, label: "interface[ethernet-1/1]"}
    sub: {at: [520, 200], kind: switch, label: "subinterface[0]"}
    ipv4: {at: [720, 200], kind: switch, label: ipv4}
    addr: {at: [900, 200], kind: host, label: "address[10.0.1.0/31]"}
  links: [root-intf, intf-sub, sub-ipv4, ipv4-addr]
simulate:
  - caption: interface is a list; the key name=ethernet-1/1 picks one entry.
    send: [{from: root, to: intf, label: "key: name", color: "#1c7ed6"}]
  - caption: subinterface is another list; index=0 picks logical subinterface 0.
    send: [{from: intf, to: sub, label: "key: index", color: "#1c7ed6"}]
  - caption: ipv4 is a container, a folder with no key and no value of its own.
    send: [{from: sub, to: ipv4, label: container, color: "#1c7ed6"}]
  - caption: address is a list keyed by ip-prefix. The full path names one exact entry, the same on every router using this model.
    send: [{from: ipv4, to: addr, label: "key: ip-prefix", color: "#2b8a3e"}]
```

### What a module looks like on disk

A YANG module is a text file, and reading one is easier than it looks: every statement is a keyword,
a name and either a semicolon or a block in braces. Here is a cut-down module written for this lesson
(not a real vendor model) that defines a list of ports:

```text
module example-ports {
  yang-version 1.1;
  namespace "urn:example:ports";
  prefix ex;

  import ietf-inet-types { prefix inet; }

  revision 2026-12-08 { description "Written for this lesson."; }

  typedef admin-state {
    type enumeration { enum enable; enum disable; }
  }

  list port {
    key "name";
    leaf name { type string; }
    leaf admin-state { type admin-state; default disable; }
    leaf mtu { type uint16 { range "1500..9500"; } }
    list address {
      key "ip-prefix";
      leaf ip-prefix { type inet:ipv4-prefix; }
    }
    leaf oper-state {
      config false;
      type enumeration { enum up; enum down; }
    }
  }
}
```

Line by line, from the top:

- **`namespace` and `prefix`** (RFC 7950 §7.1.3–7.1.4): the namespace is the module's globally
  unique name; the prefix is the short form used inside files, so `ex:port` means "the `port`
  defined by `example-ports`".
- **`import`** (§7.1.5): borrows definitions from another module. Here it takes the type
  `ipv4-prefix` from `ietf-inet-types`, so this module doesn't have to write its own pattern for
  "a valid IPv4 prefix".
- **`revision`** (§7.1.9): a dated version. A router lists the revision it implements, so a client
  can tell which version of a model it is talking to.
- **`typedef`** (§7.3): a named, reusable type. `admin-state` is defined once and used by any leaf.
- **`list port` with `key "name"`**: one entry per port, named by `name`. Inside it, `mtu` only
  accepts 1500 to 9500 (a commit with 1400 fails the range check), and the nested `address` list is
  keyed by prefix, exactly like the path in the worked example above.
- **`oper-state` with `config false`**: a value the router fills in; no client can write it.

A path into this model reads `/ex:port[name=eth1]/address[ip-prefix=10.0.1.0/31]`: the same rules
as the SR Linux path above, on a different module.

<details class="deeper"><summary>Going deeper: grouping, augment, identity and deviation</summary>

Real models are long because they reuse and extend each other. Four statements do most of that work.

- **`grouping` and `uses`** (RFC 7950 §7.12–7.13): a grouping is a named block of nodes that holds no
  data by itself; `uses` copies it in wherever it is needed. A model may define the counters once as
  a grouping and use it under every kind of interface.
- **`augment`** (§7.17): adds nodes into *another* module's tree from outside. This is how a module
  for a protocol hangs its settings under a standard interface list without editing that module, and
  why the JSON encoding prefixes augmented nodes with their own module name.
- **`identity`** (§7.18): a value that other modules can extend. An enumeration is closed (only the
  values listed), but a new module can derive a new identity from an existing base, the way new
  interface types are added without changing the base model.
- **`deviation`** (§7.20.3): a device's honest statement that it doesn't implement part of a model
  as written: a node `not-supported`, a narrower range, a different default. It lives in a separate
  module the device publishes, so clients can read it (see "how a client learns which models a
  router has" below).

There is also **`feature`** (§7.20.1): an optional part of a module that a server declares it
supports or not, so a model can contain parts that not every device implements.

</details>

```quiz
question: "Which YANG node holds a single typed value?"
choices:
  - text: "A leaf"
    correct: true
    why: "Leaves are the tips of the tree, each with a strict type."
  - text: "A container"
    why: "A container groups nodes and holds no value of its own."
  - text: "A list"
    why: "A list holds repeating entries, each a subtree identified by its key."
```

```quiz
question: "A container is marked config false. What about the leaves under it?"
choices:
  - text: "They are all read-only operational state"
    correct: true
    why: "config false is inherited by every child."
  - text: "Each leaf decides for itself"
    why: "A child can't be config true under a config false parent."
  - text: "They are writable but not saved"
    why: "config false nodes can't be written at all."
```

## Schema validation: types, leafref, must, and when

A YANG schema does more than name fields; it acts as a compiler for router configuration. Before a change touches the forwarding plane, the router checks four kinds of constraints defined in RFC 7950:

- **Type and range checks** (RFC 7950 §9): an enumeration leaf like `admin-state` accepts only `enable` or `disable`; a Maximum Transmission Unit (MTU) leaf accepts only integers inside its declared range; an IP prefix leaf must match a valid Classless Inter-Domain Routing (CIDR) pattern.
- **`leafref`** (RFC 7950 §9.9): a foreign-key pointer requiring a leaf's value to match an existing entry elsewhere in the tree. For example, attaching `ethernet-1/2.0` to `network-instance default` uses a `leafref` pointing into `/interface/subinterface`. If `ethernet-1/2` or its `subinterface 0` does not exist in the candidate, validation fails immediately.
- **`must`** (RFC 7950 §7.5.3): an XPath boolean expression enforcing cross-field invariants, such as preventing two subinterfaces from claiming overlapping subnets or forbidding an unsupported feature combination.
- **`when`** (RFC 7950 §7.21.5): makes a branch valid only when another leaf has a specific value — for instance, Virtual LAN (VLAN) tagging leaves only apply when `vlan-tagging` is `true`.

Think of YANG validation like a database schema with foreign keys. It guarantees structural integrity — every reference points to something real, every number is in bounds — before the router commits a single byte to its forwarding hardware.

What YANG validation **cannot** catch is operational intent. Setting `admin-state: disable` on your own management interface, or advertising the wrong Border Gateway Protocol (BGP) prefix, is completely valid YANG. Schema checks prevent broken syntax and dangling references; operational verification checks whether the network still works.

<details class="deeper"><summary>Going deeper: XPath in must and when, and what the validator really walks</summary>

`must` and `when` hold expressions in XML Path Language (XPath) 1.0, evaluated against the
candidate tree with the node being checked as the starting point. `..` is the parent, `current()`
is the node itself, and `deref()` follows a leafref to the node it points at. A simplified example:

```text
leaf mtu {
  type uint16;
  must ". >= ../ip-mtu + 14" {
    error-message "port MTU must leave room for the Ethernet header";
  }
}
```

If the expression is false at commit, the commit fails and the `error-message` is what you read.
Three properties matter in practice:

- **Validation is of the whole candidate**, not of the lines you changed. A `must` on a leaf you
  never touched can fail because you deleted something it depends on.
- **Order doesn't matter inside a transaction.** You may create the reference before its target in
  the same commit; only the final tree is checked.
- **Model checks are not the last word.** After the schema passes, SR Linux's management server
  hands the change to the applications that own it (routing, interfaces, access control lists (ACLs)), and each may
  refuse a combination the model allows, for example a feature the hardware can't program. The
  commit still fails as a whole.

</details>

```show
title: A leafref stops a dangling reference
text: A commit binds ethernet-1/2.0 to network-instance default before the subinterface exists.
simplifies: One router and one reference; must and when checks run the same way.
stage:
  nodes:
    app: {at: [150, 200], kind: host, label: program}
    r1: {at: [750, 200], kind: router}
  links: [app-r1]
simulate:
  - caption: The candidate binds ethernet-1/2.0 to the default network instance. That leaf is a leafref into /interface/subinterface.
    send: [{from: app, to: r1, label: commit, color: "#e8590c"}]
  - caption: Validation finds no subinterface 0 on ethernet-1/2 in the candidate, rejects the whole commit, and names the missing target. Running is unchanged.
    send: [{from: r1, to: app, label: "leafref error", color: "#c92a2a"}]
  - caption: Disabling your own management interface would pass every check. Valid YANG isn't the same as a working network.
```

```quiz
question: "Which change would pass YANG validation but still break the network?"
choices:
  - text: "Setting admin-state disable on your own management interface"
    correct: true
    why: "It's perfectly valid YANG; only operational checks show the damage."
  - text: "Setting admin-state to maybe"
    why: "The enumeration accepts only enable or disable; validation rejects it."
  - text: "Binding a subinterface that doesn't exist"
    why: "The leafref check rejects that before commit."
```

## NMDA datastores: keeping drafts, intent, and reality apart

Early management protocols blurred what an operator typed with what the router was actually doing. RFC 8342 formalized the **Network Management Datastore Architecture (NMDA)**, dividing the router's YANG tree into separate datastores with clear roles:

| Datastore | RFC 8342 section | Writable? | What it holds |
|---|---|---|---|
| **`candidate`** | §5.1.2 | Yes | A staging draft where edits accumulate without affecting live forwarding |
| **`running`** | §5.1.3 | Via commit | The active configuration the router has accepted (not necessarily saved for the next boot; that is `startup`, §5.1.1) |
| **`intended`** | §5.1.4 | No | The running configuration after system expansion (templates applied, inactive nodes stripped) |
| **`operational`** (`state`) | §5.3 | No | The merged live truth: applied configuration plus all `config false` hardware and protocol state |

```mermaid
stateDiagram-v2
  [*] --> Candidate: edit draft
  Candidate --> Validating: commit validate / commit
  Validating --> Candidate: schema or leafref error (running untouched)
  Validating --> Running: all checks pass (atomic swap)
  Running --> Intended: expand templates / inactive
  Intended --> Operational: apply to hardware + merge live state
```

### Why `intended` and `operational` can still disagree

Even after a commit succeeds, `intended` and `operational` (`state`) can differ — and that difference is some of the most valuable diagnostic data in a network:

- **Physical reality.** You set `admin-state: enable` in `running`, so `intended` says the port should be up. If the fiber is unplugged, `operational` reports `oper-state: down`, and SR Linux adds a leaf, `oper-down-reason`, that says why.
- **Pre-provisioning.** You can configure interfaces for a line card before the hardware is physically inserted into the chassis. The configuration sits in `running` and `intended`, while `operational` omits those ports until the card boots.
- **Protocol convergence.** You configure a BGP neighbor in `running`, but `operational` shows `session-state: active` until the remote peer completes the Transmission Control Protocol (TCP) handshake.

That separation is why automation follows a strict two-step rule: **write to `running`, verify against `operational` (`state`)**.

<details class="deeper"><summary>Going deeper: where each value in operational came from, and how the protocols name the datastores</summary>

`operational` holds configuration from more than one source, so RFC 8342 §5.3.4 lets a server tag
each configuration value with its **origin**. The standard origins are:

| Origin | Meaning | Example |
|---|---|---|
| `intended` | from the configuration you committed | the description you set |
| `dynamic` | from a dynamic configuration datastore | values written by a controller into a separate datastore |
| `system` | supplied by the device itself | an always-present loopback, interfaces created for the hardware present |
| `learned` | learned through a protocol | a value negotiated on the link, a setting received from the Dynamic Host Configuration Protocol (DHCP) |
| `default` | the model's default, because nothing else set it | an MTU nobody configured |
| `unknown` | the device can't tell | |

That answers a question operators ask all the time: "is this value here because someone configured
it, or because the box chose it?"

The protocols name datastores explicitly. With the Network Configuration Protocol (NETCONF), RFC
6241, a client edits `candidate` with `<edit-config>`, checks it with `<validate>`, and applies it
with `<commit>`; `<lock>` (§7.5) gives one session the datastore alone, the exclusive-candidate idea
from the next section. The NMDA update of NETCONF (RFC 8526 §3.1) adds `<get-data>` and
`<edit-data>`, which take the name of any datastore, `operational` included for reads.

One NETCONF feature is worth knowing for safe changes: the **confirmed commit** (RFC 6241 §8.4). The
client commits with `<confirmed>`, and the server rolls the change back by itself unless a second,
confirming commit arrives within the timeout, 600 seconds by default. If the change cuts off the
management session, nobody can confirm, and the router undoes it.

</details>

```show
title: Intended says up, operational says down
text: A commit enables ethernet-1/1, but the fibre is unplugged.
simplifies: One leaf in each datastore.
stage:
  nodes:
    app: {at: [150, 200], kind: host, label: program}
    r1: {at: [750, 200], kind: router}
  links: [app-r1]
tables:
  "r1: ethernet-1/1":
    columns: [datastore, value]
    rows:
      - [candidate, "admin-state: disable"]
      - [running, "admin-state: disable"]
      - [operational, "oper-state: down"]
simulate:
  - caption: The program edits the candidate. Nothing live changes.
    send: [{from: app, to: r1, label: edit candidate, color: "#1c7ed6"}]
    tables: {"r1: ethernet-1/1": {set: [[candidate, "admin-state: enable"]]}}
  - caption: Commit passes validation and swaps the candidate into running in one step. Intended now says the port should be up.
    send: [{from: app, to: r1, label: commit, color: "#e8590c"}]
    tables: {"r1: ethernet-1/1": {set: [[running, "admin-state: enable"]]}}
  - caption: Operational still says down, no-carrier. The commit succeeded; the link didn't. Verify against operational, not the commit status.
    send: [{from: app, to: r1, label: get state, color: "#1c7ed6"}, {from: r1, to: app, label: "oper-state: down (no-carrier)", color: "#c92a2a", at: 0.5}]
```

```quiz
question: "A BGP neighbour is committed to running, but operational shows session-state active. Is something wrong with the commit?"
choices:
  - text: "No; the configuration is accepted, and the session simply hasn't come up yet"
    correct: true
    why: "Intended and operational differ while the protocol converges or if the peer never answers."
  - text: "Yes; a successful commit always brings the session up"
    why: "A commit changes configuration, not the remote peer's behaviour."
  - text: "Yes; running and operational must always match"
    why: "Their difference is the diagnostic information NMDA is designed to expose."
```

```quiz
question: "Which datastore holds edits that don't affect forwarding yet?"
choices:
  - text: "candidate"
    correct: true
    why: "It's the staging draft; only a commit moves it into running."
  - text: "intended"
    why: "intended is running after expansion, and it is read-only."
  - text: "operational"
    why: "operational is the live truth, also read-only."
```

## Transactions and candidate concurrency

When you commit a candidate datastore, the router runs the change as an **atomic transaction**:

1. Validate every leaf type, `leafref`, `must`, and `when` rule across the entire candidate.
2. If **any** rule fails, reject the entire commit and leave `running` completely untouched.
3. If **every** rule passes, swap the candidate into `running` in one indivisible step so no half-applied intermediate state ever exists.

### Shared, private, and exclusive candidates

On a busy router, two people — or a human and an automation pipeline — may connect at the same time. How their drafts interact depends on the candidate mode:

- **Shared candidate**: all sessions edit the same scratchpad. If Alice stages a routing policy and Bob runs commit to change an interface description, Bob accidentally commits Alice's unfinished policy too.
- **Private candidate**: each session gets its own isolated draft. Alice and Bob cannot accidentally commit each other's unfinished edits, though the router must check for conflicts if both edit the same leaf.
- **Exclusive candidate** (or datastore lock): one session locks the candidate so no other writer can stage edits until the lock is released. Programmatic APIs such as gRPC Network Management Interface (gNMI) `Set` open an implicit private transaction on the server for each request, avoiding shared-scratchpad collisions altogether.

```show
title: A shared candidate commits someone else's draft
text: Alice and Bob edit the same router at the same time.
simplifies: Two sessions and one router; the edits are shown as labels.
stage:
  nodes:
    alice: {at: [150, 80], kind: host}
    bob: {at: [150, 320], kind: host}
    r1: {at: [750, 200], kind: router}
  links: [alice-r1, bob-r1]
tables:
  "r1: shared candidate":
    columns: [edit, by]
    rows: []
simulate:
  - caption: Alice stages a routing policy she hasn't finished reviewing.
    send: [{from: alice, to: r1, label: stage policy, color: "#1c7ed6"}]
    tables: {"r1: shared candidate": {set: [[routing policy, alice]]}}
  - caption: Bob changes an interface description and commits.
    send: [{from: bob, to: r1, label: "description + commit", color: "#e8590c"}]
    tables: {"r1: shared candidate": {set: [[description, bob]]}}
  - caption: The shared candidate goes live as a whole, so Alice's unfinished policy goes live too. Private candidates, or one gNMI Set per transaction, prevent this.
    ports: {r1:alice: {text: "policy live!", tone: bad}}
```

```quiz
question: "Why do gNMI Set requests avoid shared-candidate collisions?"
choices:
  - text: "Each Set runs as its own private transaction on the router"
    correct: true
    why: "Nothing staged by another session is swept into it."
  - text: "gNMI locks the whole router during every session"
    why: "No lock is needed; each request is isolated."
  - text: "gNMI writes straight to operational"
    why: "operational is read-only; Set writes configuration through a transaction."
```

## Native, OpenConfig, and IETF YANG models

A router can expose more than one YANG tree at the same time:

- **Native vendor models** (for example, Nokia `srl_nokia-*`): designed alongside the operating system itself, covering every feature the platform has, with no translation between the model and the software.
- **OpenConfig models** (`openconfig-*`): vendor-neutral schemas maintained by network operators covering common features such as interfaces, BGP, and network instances, so one automation script can talk to multiple vendors with the same paths.
- **Internet Engineering Task Force (IETF) models** (`ietf-*`): standards-track schemas such as `ietf-interfaces` (RFC 8343) and `ietf-yang-library` (RFC 8525), widely used for Network Configuration Protocol (NETCONF) and system metadata.

The trade-off is coverage versus portability. Native models expose every platform knob immediately; OpenConfig models let multi-vendor teams reuse paths at the cost of occasional vendor-specific deviations or extensions.

<details class="deeper"><summary>Going deeper: how a client learns which models a router has</summary>

A program can't use a path until it knows the router supports the module behind it. Three standard
ways tell it:

- **YANG library** (RFC 8525): a model about models. The router publishes, under
  `/yang-library`, every module and revision it implements, the features it turned on, the
  deviations it declares, and which datastores each module applies to.
- **gNMI Capabilities**: the answer lists each supported model (name, organization, version) and
  the encodings (`JSON_IETF`, `PROTO`, …) the router accepts.
- **NETCONF `<hello>`**: at session start both sides list their capabilities, including the YANG
  library's identity, so the client can fetch it.

A **deviation** is how a vendor says "I don't do this part of the standard model": a leaf `not-supported`,
a narrower range, a different default. Multi-vendor automation that uses OpenConfig must read the
deviations, because the same path can accept different values on two vendors.

</details>

```quiz
question: "What is the trade-off between native and OpenConfig models?"
choices:
  - text: "Native covers every platform feature; OpenConfig gives the same paths across vendors with less coverage"
    correct: true
    why: "Coverage versus portability."
  - text: "OpenConfig is faster"
    why: "Speed isn't the difference; coverage and portability are."
  - text: "Native models can't be used over gNMI"
    why: "Native models are fully available over gNMI on SR Linux."
```

## What goes wrong and how you see it

- **Broken `leafref` on commit.** An operator binds a subinterface to a routing instance before creating the subinterface (or misspells its name). Validation rejects the entire transaction, naming the exact path and missing target, while `running` stays unchanged.
- **Writing to a `config false` path.** A script tries to set `oper-state` or a counter. Because the schema marks the leaf `config false`, the router rejects the edit before it ever reaches a datastore.
- **Checking only commit status.** A script treats "commit succeeded" as proof that a link is working. Comparing `running` (`admin-state: enable`) with `state` (`oper-state: down`) reveals the mismatch immediately.
- **Shared-candidate collision.** An engineer leaves unreviewed edits in a shared candidate, and an unrelated commit pushes them live. Using private candidates or atomic API transactions eliminates this failure mode.

```quiz
question: "A script sets oper-state to up. What happens?"
choices:
  - text: "The router rejects it, because oper-state is config false"
    correct: true
    why: "State is read-only; the schema refuses the write before any datastore."
  - text: "The interface comes up"
    why: "Only physical reality can bring it up; you can only ask with admin-state."
  - text: "It is stored in candidate until the next commit"
    why: "config false leaves can't be in a candidate at all."
```

## Seen in a running lab

`auto-yang` shows each idea of this lesson on SR Linux router `r1`.

**Running against state.** After Part 1's commit, the same interface read from two datastores: the
`running` JSON holds only what was configured, while `state` adds the `config false` leaves the
router fills in, such as `oper-state` and the statistics container:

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

**A leafref refusing a commit.** Part 3's broken candidate, binding the missing `ethernet-1/9.0`,
fails `commit validate` and names the path it couldn't resolve:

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
description on its own was valid. We sent the six commands as one block, so
`At line 5` points at the fifth line, `commit validate`. The candidate in this lab is shared: until `discard now`, the two
uncommitted changes stay in it for the next session that enters candidate mode.

## Check your understanding

1. A YANG list `address` holds IPv4 prefixes on a subinterface, with `ip-prefix` as its key. Why must every configuration list in YANG define a key?

   <details class="deeper"><summary>Answer</summary>

   Without a key, neither a human nor a program can uniquely address, update, or delete one specific row in the list. The key (`[ip-prefix=10.0.1.0/31]`) makes every entry's path unambiguous and repeatable.

   </details>

2. You stage two edits in `candidate`: a valid description on `lo0`, and a binding in `network-instance default` pointing to a non-existent subinterface `ethernet-1/9.0`. When you commit, what happens to the `lo0` description in `running`?

   <details class="deeper"><summary>Answer</summary>

   Nothing is written to `running`. The missing `ethernet-1/9.0` violates a `leafref` constraint, so the router rejects the entire candidate atomically, including the valid `lo0` description.

   </details>

3. An interface has `admin-state: enable` in `running`, yet packets cannot cross it. Which NMDA datastore tells you whether the link is actually up, and why can the two datastores disagree?

   <details class="deeper"><summary>Answer</summary>

   The `operational` (`state`) datastore. `running` records only what you asked for; `operational` combines applied configuration with live physical and protocol reality, such as a cut cable or an unplugged transceiver.

   </details>

4. Why might a team choose OpenConfig YANG models for core interface and BGP automation, yet still use native vendor YANG models for platform-specific features?

   <details class="deeper"><summary>Answer</summary>

   OpenConfig provides vendor-neutral paths so one script works across multiple router vendors, whereas native models cover all of a platform's hardware and software knobs that vendor-neutral schemas may not model yet.

   </details>

## Where you'll see this

- `auto-yang`: walking SR Linux's YANG tree, comparing `running` against `state` on a disabled link, watching `leafref` validation reject a broken candidate, and committing a loopback atomically.
- `auto-gnmi`: addressing the exact same YANG paths over the network with `JSON_IETF` encoding and atomic `Set` transactions.
- `auto-telemetry`: subscribing directly to `config false` operational leaves and counter containers in the `state` datastore.
- `auto-config-as-code`: diffing declarative JavaScript Object Notation (JSON) intent files against the `running` datastore while ignoring `config false` operational fields.

## Reference

- [RFC 7951 §4, §5, §6.1, §6.8, §6.9](https://www.rfc-editor.org/rfc/rfc7951): JSON encoding of YANG data: module-qualified names, containers and lists, 64-bit and `decimal64` numbers as strings, `identityref`, `empty` as `[null]`.
- [RFC 7950 §7.5.3, §7.21.5, §8.3.3, §9.9, §10.1.1, §10.3.1](https://www.rfc-editor.org/rfc/rfc7950): `must`, `when`, validation of the whole datastore, `leafref`, and the `current()` and `deref()` XPath functions.
- [RFC 8342 §5.1.1–§5.1.4, §5.3](https://www.rfc-editor.org/rfc/rfc8342#section-5): NMDA datastores; `<intended>` is read-only; §5.3.2 missing resources.
- [RFC 8525](https://www.rfc-editor.org/rfc/rfc8525): YANG library.
- [RFC 7950 §7.1.3–7.1.9, §7.3, §7.12–7.13, §7.17, §7.18, §7.20.1, §7.20.3](https://www.rfc-editor.org/rfc/rfc7950#section-7): namespace, prefix, import, revision, typedef, grouping and uses, augment, identity, feature and deviation (What a module looks like).
- [RFC 6991](https://www.rfc-editor.org/rfc/rfc6991): `ietf-inet-types`, home of the `ipv4-prefix` type used in the example module.
- [RFC 8343](https://www.rfc-editor.org/rfc/rfc8343): `ietf-interfaces`; the interface `type` leaf is an `identityref` with base `interface-type`.
- [RFC 8342 §5.3.4](https://www.rfc-editor.org/rfc/rfc8342#section-5.3.4): origin annotations in `<operational>`: intended, dynamic, system, learned, default, unknown.
- [RFC 6241 §7.5, §8.3, §8.4](https://www.rfc-editor.org/rfc/rfc6241#section-8.4): NETCONF `<lock>`, the candidate capability with `<commit>`, and confirmed commit with its 600-second default timeout.
- [RFC 8526 §3.1](https://www.rfc-editor.org/rfc/rfc8526#section-3.1): NMDA operations `<get-data>` and `<edit-data>`.
- [OpenConfig gNMI Specification §3.2](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md): Capabilities (supported models and encodings).
- [SR Linux data center fabric blueprint: Fabric management (community guide, not Nokia documentation)](https://jerrodgerth.github.io/dc-blueprint/mgmt/mgmt-cli): YANG validation followed by application validation at commit.
