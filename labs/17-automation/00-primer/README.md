# Network automation basics

Ten routers can be run by hand. A thousand can't: every change typed a thousand times, every check
read off a thousand screens, and one typo away from an outage. Automation means letting programs do
that work. This module shows how a modern router is built to be driven by programs. This lesson
comes first: the ideas the labs then show you live, with no commands.

## Why typing and reading the screen breaks

The first automation tools did what a person does: log in, type a command into the Command-Line
Interface (CLI), and read the text that comes back. Reading text meant for humans is called
**screen-scraping**, and it breaks in quiet, frustrating ways:

- The output is laid out for eyes, not programs. A column shifts when a name gets longer, and the
  program reads the wrong field.
- A software upgrade changes a heading or a word, and every script that searched for it fails.
- Changes are typed a line at a time. If line 12 of 20 fails, the router is left half-changed, and
  the script has to work out what to undo.
- To notice a change, the script has to ask again and compare, over and over.

Think of keeping accounts by photographing someone else's handwritten ledger and reading the photos.
It works until they change their handwriting.

```show
title: A script that reads the screen breaks on an upgrade
text: The same script runs against two routers before and after one of them is upgraded.
simplifies: One command and one field; real scripts scrape dozens of commands.
stage:
  nodes:
    script: {at: [150, 200], kind: host, label: automation script}
    r1: {at: [750, 80], kind: router}
    r2: {at: [750, 320], kind: router, label: r2 · upgraded}
  links: [script-r1, script-r2]
tables:
  "script's result":
    columns: [router, "state read from column 3"]
    rows: []
simulate:
  - caption: The script logs in to r1, types show interface, and reads the third column of the text that comes back.
    send: [{from: script, to: r1, label: show interface, color: "#1c7ed6"}, {from: r1, to: script, label: text table, color: "#c2255c", at: 0.5}]
    tables: {"script's result": {set: [[r1, up]]}}
  - caption: r2 runs newer software that added a column. Column 3 now holds the speed, and the script reads it as the state.
    send: [{from: script, to: r2, label: show interface, color: "#1c7ed6"}, {from: r2, to: script, label: text table (new layout), color: "#c2255c", at: 0.5}]
    tables: {"script's result": {set: [[r2, "25G (wrong field)"]]}}
  - caption: Nothing failed loudly. The script carries on with a wrong value, which is how screen-scraping usually breaks.
```

```quiz
question: "A script types 20 configuration lines and line 12 fails. What is the router's state?"
choices:
  - text: "Half-changed: lines 1–11 are applied, and the script must work out what to undo"
    correct: true
    why: "Typing line by line has no all-or-nothing; that's what transactions fix."
  - text: "Unchanged, because the CLI rolls back automatically"
    why: "A plain CLI session applies each line as it's typed."
  - text: "Fully changed, because the CLI skips bad lines"
    why: "Lines after the failure may never be sent, and the ones before stay."
```

## A data model: the router as a tree of named values

The fix is to describe everything the router knows, its configuration and its live state, as
**structured data** with an agreed shape, the **data model**. Programs then read and write named
values instead of text. The language used to write these models is **Yet Another Next Generation
(YANG)**.

A YANG model is a tree. **Containers** group related things, **lists** hold many entries of the same
kind, each named by a **key**, and **leaves** hold the actual values, each with a type: a number in a
range, an address, one of a few words. Every value has a **path** from the top of the tree, much like
a file's path on a disk.

```mermaid
flowchart TD
  ROOT["/"] --> IF["interface<br/>(a list, key: name)"]
  IF --> E1["name = ethernet-1/1"]
  E1 --> AS["admin-state = enable"]
  E1 --> OS["oper-state = up"]
  E1 --> ST["statistics"]
  ST --> IO["in-octets = 1834221"]
```

The path to that interface's admin state is `/interface[name=ethernet-1/1]/admin-state`. The part in
brackets picks one entry out of the list by its key. The same path, the same type and the same
meaning hold on every router that uses the model, whatever its CLI looks like.

On SR Linux the model comes first: the CLI is just a view of it. Everything you can show or set in
the CLI is a path in the tree, so anything a person can do, a program can do with the same paths.

<details class="deeper"><summary>Going deeper: what a YANG module looks like</summary>

A model is written as text in **modules**, defined by Request for Comments (RFC) 7950 (YANG 1.1). Each module has a name, a
**namespace** (a unique identifier so two vendors' `interface` lists never collide), a short
**prefix** and dated **revisions**. A small, illustrative piece of an interface model:

```text
module example-interfaces {
  namespace "urn:example:interfaces";
  prefix ex-if;
  revision 2025-01-10;

  list interface {
    key "name";
    leaf name        { type string { pattern 'ethernet-[0-9]+/[0-9]+|mgmt0'; } }
    leaf admin-state { type enumeration { enum enable; enum disable; } default enable; }
    leaf mtu         { type uint16 { range "1500..9500"; } }
    leaf oper-state  { config false; type enumeration { enum up; enum down; } }
  }
}
```

The building blocks, each with what it gives a program:

- **container**: a named group with no value of its own (`statistics`). One of it, never a list.
- **list** with a **key**: many entries, each found by its key leaf or leaves. Two entries can't
  share a key, so a path with `[name=…]` always points at exactly one.
- **leaf**: one typed value. **leaf-list**: several values of one type (a list of Domain Name System (DNS) servers).
- **Types**: built-in ones (`uint8` … `uint64`, `int32`, `string`, `boolean`, `enumeration`,
  `decimal64`, `union`, `identityref`) narrowed with `range`, `length` and `pattern`. A typo like
  `admin-state enabel` is caught by the type before it reaches the router's software.
- **leafref**: a leaf whose value must match a leaf somewhere else. A subinterface that refers to
  a network instance that doesn't exist fails the commit.
- **config false**: marks state. A program can read it but no Set can write it.
- **must** and **when**: rules across leaves ("the maximum transmission unit (MTU) must be at least the Internet Protocol (IP) MTU"), checked at
  commit.
- **augment** and **deviation**: one module adds nodes to another's tree, or a vendor declares
  where it does not follow a standard model.

Three families of models exist side by side. The **IETF** publishes standard models as RFCs (RFC
8343 for interfaces). **OpenConfig**, written by network operators, publishes vendor-neutral models
used widely with gNMI. Every vendor also ships **native** models of its own software. SR Linux's
native models are the source of its CLI; it can also serve OpenConfig models when that is enabled.

</details>

```show
title: Reading one leaf by its path
text: A program asks two routers from different vendors for the same path.
simplifies: Two routers that share a model; the encoding is shown as a single value.
stage:
  nodes:
    app: {at: [150, 200], kind: host, label: program}
    r1: {at: [750, 80], kind: router}
    r2: {at: [750, 320], kind: router}
  links: [app-r1, app-r2]
simulate:
  - caption: The program asks for /interface[name=ethernet-1/1]/admin-state. The part in brackets picks one entry of the interface list by its key, name.
    send:
      - from: app
        to: r1
        label: Get
        color: "#1c7ed6"
        pdu: {proto: Get, Path: "/interface[name=…]/admin-state"}
  - caption: r1 answers with a typed value, not a line of text. Nothing depends on columns or headings.
    send:
      - from: r1
        to: app
        label: value
        color: "#c2255c"
        pdu: {proto: Get reply, admin-state: enable}
  - caption: r2 uses the same model, so the same path, type and meaning work there too, whatever its CLI looks like.
    send: [{from: app, to: r2, label: Get · same path, color: "#1c7ed6"}, {from: r2, to: app, label: "admin-state: enable", color: "#c2255c", at: 0.5}]
```

```quiz
question: "In /interface[name=ethernet-1/1]/admin-state, what does [name=ethernet-1/1] do?"
choices:
  - text: "Picks one entry out of the interface list by its key"
    correct: true
    why: "Lists hold many entries of the same kind, each named by a key."
  - text: "Filters the output to lines containing ethernet-1/1"
    why: "That's text searching; a path addresses one exact node in the tree."
  - text: "Sets the interface's name"
    why: "It selects an entry; it doesn't change anything."
```

## Configuration and state

The tree holds two kinds of value, and keeping them apart is half of automation:

- **Configuration** is what you asked for: the interface should be enabled, its address should be
  10.0.0.1/31, the routing session should peer with 10.0.0.2.
- **State** is what is actually true right now: the interface is down, the session is
  establishing, 1,834,221 bytes have arrived. You can read state but never set it.

In the tree above, `admin-state` is configuration and `oper-state` and `in-octets` are state. A
check that a change worked compares the two: you set `admin-state` to enable, and then you wait for
`oper-state` to say up.

```show
title: You set configuration, the router reports state
text: An interface is enabled, and the program waits for it to come up.
simplifies: One router and two leaves.
stage:
  nodes:
    app: {at: [150, 200], kind: host, label: program}
    r1: {at: [750, 200], kind: router}
  links: [app-r1]
tables:
  "r1: ethernet-1/1":
    columns: [leaf, kind, value]
    rows:
      - [admin-state, configuration, disable]
      - [oper-state, state, down]
simulate:
  - caption: The program sets admin-state to enable. That's configuration, what you ask for.
    send: [{from: app, to: r1, label: "set admin-state enable", color: "#1c7ed6"}]
    tables: {"r1: ethernet-1/1": {set: [[admin-state, configuration, enable]]}}
  - caption: The link comes up a moment later. oper-state is state, what is true now, and nobody can set it.
    tables: {"r1: ethernet-1/1": {set: [[oper-state, state, up]]}}
  - caption: The program reads oper-state to check the change worked. Comparing the two is how automation verifies itself.
    send: [{from: app, to: r1, label: get oper-state, color: "#1c7ed6"}, {from: r1, to: app, label: up, color: "#c2255c", at: 0.5}]
```

```quiz
question: "Which of these could a program set: admin-state, oper-state or in-octets?"
choices:
  - text: "Only admin-state; the other two are state"
    correct: true
    why: "State reports what is true; you can read it but never set it."
  - text: "All three"
    why: "oper-state and in-octets are measurements, not requests."
  - text: "Only in-octets, to reset counters"
    why: "Counters are state; you can't write them through the model."
```

## Datastores and transactions

A router holds several copies of the tree, called **datastores**:

| Datastore | What it holds |
|---|---|
| **running** | the configuration the router is using now |
| **candidate** | a private draft: your changes, not yet in use |
| **state** | the running configuration plus all live state |

You make changes in a candidate. Nothing happens to the router while you edit. When you **commit**,
the router checks the whole draft first, that every value has the right type, that every reference
points at something that exists, and only then applies all of it at once. If any part is invalid,
none of it is applied. That all-or-nothing change is a **transaction**.

Think of an online shopping basket. You add and remove things as you like, nothing is charged, and
at the checkout either the whole order goes through or none of it does. The router is never left
with half a change.

<details class="deeper"><summary>Going deeper: the standard datastores (NMDA) and SR Linux's names</summary>

The IETF's Network Management Datastore Architecture (NMDA, RFC 8342) names the copies precisely:

| NMDA datastore | What it holds | Writable? |
|---|---|---|
| `<startup>` | configuration loaded at boot (optional) | yes |
| `<candidate>` | a draft, committed into running (optional) | yes |
| `<running>` | the current configuration | yes |
| `<intended>` | running after templates and inactive parts are processed | no |
| `<operational>` | what the device is really using, plus all state (`config false`) | no |

The gap between `<intended>` and `<operational>` is where things go wrong quietly: you configured
an address on a line card that isn't installed, so it is intended but not operational.

SR Linux uses its own names for the same ideas. **running** and **candidate** match. **state** plays
the role of `<operational>`: the configuration in use plus every state leaf. **tools** holds
operations rather than data (clear a counter, restart a process). Candidates come in three kinds:
a **shared** one that every session edits together (what plain `enter candidate` opens), a
**private** one per session (`enter candidate private`), and an **exclusive** one that locks out
other editors (`enter candidate exclusive`). Startup
is a saved file (`/etc/opt/srlinux/config.json`) written by `save startup`, not a separate tree.

Before applying a candidate, the commit runs every check the model defines: types, ranges,
patterns, keys, leafrefs, `must` and `when`. Then the router's own applications validate it too
(the routing process may reject a combination the model allows). Only if every check passes does
running change.

</details>

```show
title: A candidate, a commit, all or nothing
text: Two attempts to commit a three-line change.
simplifies: One router; the checks are shown as a single step.
stage:
  nodes:
    app: {at: [150, 200], kind: host, label: program}
    r1: {at: [750, 200], kind: router}
  links: [app-r1]
tables:
  "r1 datastores":
    columns: [datastore, holds]
    rows:
      - [running, version A]
      - [candidate, "-"]
simulate:
  - caption: The program edits a private candidate. Three changes go in; the router keeps running version A.
    send: [{from: app, to: r1, label: edit candidate, color: "#1c7ed6"}]
    tables: {"r1 datastores": {set: [[candidate, "A + 3 changes"]]}}
  - caption: Commit. One change refers to an interface that doesn't exist, so the whole draft is rejected. Running is still exactly A.
    send: [{from: app, to: r1, label: commit, color: "#1c7ed6"}, {from: r1, to: app, label: "rejected · bad reference", color: "#c92a2a", at: 0.5}]
  - caption: The program fixes the draft and commits again. Every check passes, and all three changes go live at once.
    send: [{from: app, to: r1, label: commit, color: "#1c7ed6"}]
    tables: {"r1 datastores": {set: [[running, version B], [candidate, "-"]]}}
```

```quiz
question: "One value in a candidate fails validation at commit. What is applied?"
choices:
  - text: "Nothing; a transaction applies all of the change or none of it"
    correct: true
    why: "The router checks the whole draft before applying any of it."
  - text: "Every valid value, skipping the bad one"
    why: "That would leave a half-change, which transactions exist to prevent."
  - text: "Everything up to the bad value"
    why: "Order doesn't matter; the commit is all or nothing."
```

## gNMI: talking to the model over the network

A model needs a way in from outside. The **gRPC Network Management Interface (gNMI)** is one. It runs
over **gRPC**, a remote procedure call (RPC) framework that carries requests and answers over
HyperText Transfer Protocol (HTTP) version 2, encrypted with Transport Layer Security (TLS). It has
four operations:

| Operation | What it does |
|---|---|
| **Capabilities** | "which models and encodings do you support?" |
| **Get** | read the values under one or more paths |
| **Set** | change configuration, as one transaction |
| **Subscribe** | stream values to me as they change, or on a timer |

Values travel in an **encoding**, most often JavaScript Object Notation (JSON), which a program reads
directly into its own data. A Get of the interface above might return:

```json
{
  "name": "ethernet-1/1",
  "admin-state": "enable",
  "oper-state": "up"
}
```

Another protocol, the **Network Configuration Protocol (NETCONF)**, does the same job with the same models over Secure Shell (SSH); the
labs use gNMI.

<details class="deeper"><summary>Going deeper: what gNMI and NETCONF carry on the wire</summary>

**The layers.** gNMI messages are Protocol Buffers (protobuf), a compact binary format defined by
`gnmi.proto`. gRPC wraps each message with a 5-byte prefix (a compressed flag and a 4-byte length)
and carries it in HTTP/2 DATA frames on one Transmission Control Protocol (TCP) connection, usually
inside TLS. One connection carries many calls at once as separate HTTP/2 streams, so a long
Subscribe doesn't block a Get. The Internet Assigned Numbers Authority (IANA) registered TCP port
9339 for gNMI; SR Linux listens on 57400 by default.

**A path is a list of elements**, not a string. `/interface[name=ethernet-1/1]/admin-state` travels
as two `PathElem`s: `{name: "interface", key: {"name": "ethernet-1/1"}}` and
`{name: "admin-state"}`. A request may also carry a **prefix** path that every other path in it is
relative to, and an **origin** that says which family of models the path belongs to (for example
`openconfig`). `*` matches any element and `...` any number of levels.

**Answers are Notifications.** Each holds a timestamp (nanoseconds since 1 January 1970), a prefix,
and a list of **updates** (path and typed value) and **deletes** (paths that went away). The
timestamp is when the router took the value, not when it was sent, so a collector can line up
samples from many routers.

**Encodings** say how a value is written: `JSON`, `JSON_IETF` (RFC 7951: names that cross into
another module are written `module:name`, and 64-bit numbers become strings so JavaScript can't
round them), `PROTO` (typed protobuf values, the most compact), `ASCII` (the device's own text) and
`BYTES`. A router lists the ones it supports in its Capabilities answer.

**One Set, one transaction.** A SetRequest may hold deletes, replaces and updates. The gNMI
specification (§3.4.3) has the target apply them in that order, deletes then replaces then updates,
and roll all of them back if any one fails.

**NETCONF** (RFC 6241) does the same job with Extensible Markup Language (XML) over SSH on TCP port
830 (RFC 6242). Its operations are named for datastores: `<get-config>`, `<edit-config>` (with
`merge`, `replace`, `create`, `delete` and `remove`), `<lock>`, `<commit>` and
`<commit><confirmed/>` (default timeout 600 seconds, RFC 6241 §8.4). RESTCONF (RFC 8040) maps the
same models to HTTP methods: GET, POST, PUT, PATCH, DELETE.

</details>

```show
title: The four gNMI operations
text: A program and r1 over one gRPC connection, encrypted with TLS.
simplifies: One router; each operation shown as one request and one reply.
stage:
  nodes:
    app: {at: [150, 200], kind: host, label: program}
    r1: {at: [750, 200], kind: router}
  links: [app-r1]
simulate:
  - caption: Capabilities asks which models and encodings r1 supports.
    send: [{from: app, to: r1, label: Capabilities, color: "#1c7ed6"}, {from: r1, to: app, label: "models, JSON", color: "#c2255c", at: 0.5}]
  - caption: Get reads values under a path; they come back as JSON, ready for the program to use.
    send: [{from: app, to: r1, label: Get, color: "#1c7ed6"}, {from: r1, to: app, label: "{admin-state: enable}", color: "#c2255c", at: 0.5}]
  - caption: Set changes configuration as one transaction.
    send: [{from: app, to: r1, label: Set, color: "#e8590c"}, {from: r1, to: app, label: OK, color: "#c2255c", at: 0.5}]
  - caption: Subscribe asks once, and r1 keeps sending values as they change or on a timer.
    send: [{from: app, to: r1, label: Subscribe, color: "#1c7ed6"}, {from: r1, to: app, label: update, color: "#2b8a3e", at: 0.5}, {from: r1, to: app, label: update, color: "#2b8a3e", at: 1.0}]
```

```quiz
question: "Which gNMI operation would a collector use to watch interface states continuously?"
choices:
  - text: "Subscribe"
    correct: true
    why: "It asks once and the router keeps sending updates."
  - text: "Get, every few seconds"
    why: "That's polling, which misses what happens between requests."
  - text: "Capabilities"
    why: "Capabilities only lists supported models and encodings."
```

## Set: update, replace and the same result twice

A Set says what to change at a path, in one of three ways:

- **Update** merges: the values you send are added or changed, and anything else under that path is
  left alone.
- **Replace** makes the path **exactly** what you send: anything under it that you didn't send is
  removed.
- **Delete** removes the path and everything under it.

One Set can carry several of each, and they're applied together as one transaction.

The difference matters. Say an interface has two addresses and you send a Set with one. As an
update, the interface ends with both; as a replace, it ends with only the one you sent. Replace is
what lets a program say "this is how it should be" without first finding out how it is now.

That leads to the property automation wants most: **idempotence**. Applying the same Set once or ten
times leaves the router in the same state, so a program can simply send the desired configuration
again whenever it's unsure, without making things worse.

```show
title: Update merges, replace makes it exactly so
text: An interface holds two addresses, and a program sends a Set with one.
simplifies: Addresses shortened to A and B.
stage:
  nodes:
    app: {at: [150, 200], kind: host, label: program}
    r1: {at: [750, 200], kind: router}
  links: [app-r1]
tables:
  "r1: interface addresses":
    columns: [address]
    rows:
      - [A]
      - [B]
simulate:
  - caption: Update with address A. A is already there and B is left alone, so the interface still has both.
    send: [{from: app, to: r1, label: "update: [A]", color: "#e8590c"}]
  - caption: Replace with address A. The path becomes exactly what was sent, so B is removed.
    send: [{from: app, to: r1, label: "replace: [A]", color: "#e8590c"}]
    tables: {"r1: interface addresses": {del: [B]}}
  - caption: Send the same replace again, and nothing changes. That's idempotence; a program can resend the desired state whenever it's unsure.
    send: [{from: app, to: r1, label: "replace: [A]", color: "#e8590c"}]
```

```quiz
question: "An interface has addresses A and B. You send a replace with only A. What remains?"
choices:
  - text: "Only A"
    correct: true
    why: "Replace makes the path exactly what you send."
  - text: "A and B"
    why: "That's what an update would leave."
  - text: "Nothing"
    why: "That's delete."
```

```quiz
question: "Why does automation value idempotence?"
choices:
  - text: "Sending the same desired state again can't make things worse, so a program can simply resend it"
    correct: true
    why: "Applying once or ten times gives the same result."
  - text: "It makes each Set faster"
    why: "Speed isn't the point; safety of repeating is."
  - text: "It stops anyone else changing the router"
    why: "Others can still change it; idempotence is about repeating your own change."
```

## Telemetry: streaming instead of polling

The traditional way to watch a network is **polling**: every five minutes, ask each router for its
counters, often with the Simple Network Management Protocol (SNMP). Anything that happens between two
polls is invisible. A link that fails for twenty seconds and comes back looks fine at both polls; a
burst that fills a link for one minute is averaged into five.

**Streaming telemetry** turns it round. A collector subscribes once, and the router **pushes**
values as they arrive. A subscription picks paths and a mode:

- **Sample**: send the value every N seconds, whether it changed or not. Right for counters.
- **On change**: send only when the value changes. Right for states, such as an interface going
  down, which then arrives within moments.
- **Target defined**: let the router choose per leaf, sampling counters and sending states on
  change.

```mermaid
sequenceDiagram
  participant C as collector
  participant R as router
  C->>R: Subscribe: interface oper-state, on change
  R->>C: ethernet-1/1 oper-state up
  Note over R: the link fails
  R->>C: ethernet-1/1 oper-state down
  Note over R: the link recovers
  R->>C: ethernet-1/1 oper-state up
```

There's a trade-off in the **cadence**, how often samples come: every second sees short bursts
but costs the router and the collector ten times as much work as every ten seconds. Choose it per
path, by how fast that value matters.

<details class="deeper"><summary>Going deeper: subscription modes in the gNMI specification, and why SNMP counters wrap</summary>

A SubscribeRequest carries a **SubscriptionList** with one of three list modes:

- **STREAM**: long-lived; the router keeps sending until the collector closes the call. Every
  subscription in the list then has its own mode: `SAMPLE` (with `sample_interval` in nanoseconds,
  so 10 s is `10000000000`), `ON_CHANGE` or `TARGET_DEFINED`.
- **ONCE**: send the current values, then close. A Get with subscription semantics.
- **POLL**: send current values each time the collector sends a Poll message. Polling, but over one
  open connection.

Two options tune a SAMPLE subscription. `suppress_redundant` skips a sample whose value didn't
change. `heartbeat_interval` then forces one out anyway every so often, so the collector can tell
"unchanged" from "router gone silent". With ON_CHANGE, a heartbeat does the same job.

The first thing a STREAM subscription sends is every current value under the paths, and then a
message with `sync_response: true`. That marker tells the collector "you now have a complete
picture; everything after this is a change". A collector that missed the marker can't tell the
start-up dump from real changes.

**Why counters need care.** SNMP's original interface counters (`ifInOctets`, RFC 2863) are 32
bits, so they wrap back to zero after 4,294,967,295 bytes. At 10 gigabits per second that is every
3.4 seconds, faster than any poll interval, so a 5-minute poll can't tell how many times it
wrapped. The 64-bit "high capacity" counters (`ifHCInOctets`) fix that. Model-driven counters such
as `in-octets` are 64-bit from the start, and a collector computes a rate from the difference
between two samples divided by the difference between their timestamps.

</details>

```show
title: Polling misses what streaming catches
text: A link fails for twenty seconds between two five-minute polls.
simplifies: One router, one leaf; times compressed.
stage:
  nodes:
    poller: {at: [150, 80], kind: host, label: SNMP poller}
    coll: {at: [150, 320], kind: host, label: telemetry collector}
    r1: {at: [750, 200], kind: router}
  links: [poller-r1, coll-r1]
simulate:
  - caption: At 10:00 the poller asks, and the link is up. The collector has subscribed on change to oper-state.
    send: [{from: poller, to: r1, label: poll, color: "#1c7ed6"}, {from: coll, to: r1, label: Subscribe · on change, color: "#1c7ed6"}]
  - caption: At 10:02 the link fails. r1 pushes the change to the collector within moments.
    send: [{from: r1, to: coll, label: oper-state down, color: "#c92a2a"}]
  - caption: Twenty seconds later it recovers, and r1 pushes that too.
    send: [{from: r1, to: coll, label: oper-state up, color: "#2b8a3e"}]
  - caption: At 10:05 the poller asks again and sees up. Both polls say up; the poller never knew.
    send: [{from: poller, to: r1, label: poll, color: "#1c7ed6"}, {from: r1, to: poller, label: up, color: "#c2255c", at: 0.5}]
```

```quiz
question: "Which subscription mode suits an interface's oper-state?"
choices:
  - text: "On change, so a failure arrives within moments and nothing is sent while it's stable"
    correct: true
    why: "States change rarely and matter at once."
  - text: "Sample every 60 seconds"
    why: "A short outage between samples could be missed or reported late."
  - text: "Sample every second"
    why: "That works but sends the same value over and over; on change is cheaper and just as fast."
```

```quiz
question: "Why not sample every counter every second?"
choices:
  - text: "It costs the router and the collector ten times the work of every ten seconds; pick cadence by how fast each value matters"
    correct: true
    why: "Cadence is a trade-off between detail and load."
  - text: "Counters can't be sampled faster than SNMP polls"
    why: "Streaming can be much faster than polling; the limit is cost."
  - text: "Counters only change every ten seconds"
    why: "They change with every packet."
```

## Configuration as code

The last step treats the network's configuration like software. The **desired state**, what every
router's configuration should be, is kept in files under version control. A change is an edit to
those files, reviewed like code, and a program pushes it to the routers.

That makes some useful things possible:

- **Diff**: before pushing, compare the desired configuration with what's running, and see exactly
  what will change.
- **Drift**: someone fixed something by hand at 3 a.m. and never wrote it down. Comparing running
  with desired shows the difference, the drift, so it can be adopted or undone.
- **Commit confirmed**: apply a change, and have the router undo it by itself unless you confirm
  within, say, five minutes. If the change cuts you off from the router, you never confirm, and the
  router rolls back.
- **Rollback**: every commit is kept, so going back to the last good configuration is one step.
- **Validate**: run checks before and after the change, from telemetry and Get, and roll back if
  they fail.

Think of a safety rope. A climber can try a hard move because the rope catches the fall. Commit
confirmed and rollback are the rope; checks tell you that you've slipped.

```show
title: Commit confirmed catches a change that cuts you off
text: A change from the desired-state files goes wrong.
simplifies: One router; the confirm timer is shortened.
stage:
  nodes:
    repo: {at: [150, 80], kind: host, label: desired state (git)}
    app: {at: [150, 320], kind: host, label: deploy program}
    r1: {at: [750, 200], kind: router}
  links: [repo-app, app-r1]
tables:
  "r1":
    columns: [running, confirm timer]
    rows:
      - [version 7, "-"]
simulate:
  - caption: A reviewed edit is merged. The program diffs desired against running and shows exactly what will change.
    send: [{from: repo, to: app, label: desired v8, color: "#1c7ed6"}, {from: app, to: r1, label: get running, color: "#1c7ed6", at: 0.5}]
  - caption: It commits with confirm in 5 minutes. The change applies, but it breaks the management path.
    send: [{from: app, to: r1, label: commit confirmed 5m, color: "#e8590c"}]
    tables: {"r1": {set: [[version 8, "4:59"]]}}
    links: {app:r1: down}
  - caption: The confirm never arrives. When the timer ends, r1 rolls itself back to version 7, and the program can reach it again.
    links: {app:r1: up}
    tables: {"r1": {set: [[version 7 (rolled back), "-"]]}}
```

```quiz
question: "Someone fixed a router by hand at 3 a.m. How does configuration as code reveal it?"
choices:
  - text: "Comparing running with desired shows the difference, the drift"
    correct: true
    why: "Drift can then be adopted into the files or undone."
  - text: "The router refuses manual changes"
    why: "Routers accept manual changes; detecting them is the job."
  - text: "Commit confirmed undoes it automatically"
    why: "Commit confirmed only protects a change you just made."
```

```quiz
question: "A change cuts you off from the router. What makes it recover without you?"
choices:
  - text: "Commit confirmed: you can't confirm, so the router rolls back when its timer ends"
    correct: true
    why: "The router undoes the change itself unless told to keep it."
  - text: "Rollback, which runs automatically after every commit"
    why: "Rollback is one step you take; commit confirmed is the automatic one."
  - text: "Idempotence"
    why: "Resending the same config doesn't help if you can't reach the router."
```

## Seen in a running lab

In `auto-yang`, SR Linux router `r1` shows its configuration as the model's tree. After Task 1 sets a
description on `ethernet-1/1`, the flat view prints every configured leaf as one full path:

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

`running` holds only what was configured. Whether the port is actually up is state, read from the
other datastore with the same path:

```text
r1# info flat from state interface ethernet-1/1 oper-state
/ interface ethernet-1/1 oper-state up
```

## Check your understanding

1. A script reads the third column of a CLI table to find each interface's state. After an upgrade it
   reports every interface as down. What's the likely cause, and what would avoid it?

   <details class="deeper"><summary>Answer</summary>

   The output's layout changed, so the script reads a different column. Reading `oper-state` by its
   path in the model avoids it: the path and its meaning don't change with how the CLI prints it.

   </details>

2. You set an interface's admin state to enable and commit. What do you read to know it worked?

   <details class="deeper"><summary>Answer</summary>

   Its oper-state, which is state: what is actually true. The admin state is only what you asked
   for; the link can still be down for a reason outside your configuration.

   </details>

3. An interface has addresses A and B. You send a Set containing only A. What does the interface have
   afterwards with an update, and with a replace?

   <details class="deeper"><summary>Answer</summary>

   Update: A and B, because an update only adds and changes. Replace: only A, because a replace makes
   the path exactly what you sent.

   </details>

4. A link drops for fifteen seconds every hour. Your monitoring polls every five minutes and has never
   seen it. What would catch it?

   <details class="deeper"><summary>Answer</summary>

   An on-change subscription to the interface's oper-state. The router pushes the change the moment
   it happens, so the drop arrives whether or not anyone happened to ask.

   </details>

## Where you'll see this

- `auto-yang`: the model behind the CLI, paths, configuration versus state, datastores and
  transactions.
- `auto-gnmi`: Capabilities, Get and Set, encodings, update versus replace, and idempotent
  configuration.
- `auto-telemetry`: subscriptions in sample, on-change and target-defined modes, and choosing a cadence.
- `auto-config-as-code`: desired state, diffs and drift, commit confirmed, rollback and validating a
  change with checks.

## Reference

- [RFC 7950: The YANG 1.1 Data Modeling Language](https://www.rfc-editor.org/rfc/rfc7950), §7 (statements: `container`, `list`, `leaf`, `leaf-list`, `must`, `when`, `augment`, `deviation`), §9 (built-in types, `leafref`): Going deeper on YANG modules.
- [RFC 8343 §5](https://www.rfc-editor.org/rfc/rfc8343#section-5): the IETF interfaces YANG module.
- [RFC 8342 §5.1.1–§5.1.4, §5.3](https://www.rfc-editor.org/rfc/rfc8342#section-5): NMDA datastores `<startup>`, `<candidate>`, `<running>`, `<intended>` (read-only) and `<operational>`; §5.3.2 for configuration that is intended but not operational.
- [Nokia SR Linux 25.10 Configuration Basics: Configuration management](https://documentation.nokia.com/srlinux/25-10/books/config-basics/configuration-management.html): shared (CLI default), private and exclusive candidates; startup file `/etc/opt/srlinux/config.json` and `save startup`.
- [SR Linux data center fabric blueprint: Fabric management (community guide, not Nokia documentation)](https://jerrodgerth.github.io/dc-blueprint/mgmt/mgmt-cli): commit validation by the YANG model, then by the applications.
- [OpenConfig gNMI Specification](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md): §2.1 and §2.2.1 (timestamp: nanoseconds since the Unix epoch, time the data was collected), §2.2.2 (`PathElem`), §2.3 (encodings), §2.7 (origin), §3.4 and §3.4.3 (Set order delete → replace → update, all or nothing), §3.5.1.2–§3.5.1.5 (Subscribe modes, `sample_interval`, `suppress_redundant`, `heartbeat_interval`), §3.5.1.4 and §3.5.2.3 (`sync_response`).
- [gNMI path conventions: Wildcards in paths](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-path-conventions.md): `*` (one level) and `...` (any number of levels).
- [gRPC over HTTP2 protocol](https://github.com/grpc/grpc/blob/master/doc/PROTOCOL-HTTP2.md): length-prefixed message (1-byte compressed flag, 4-byte length).
- [IANA Service Name and Transport Protocol Port Number Registry](https://www.iana.org/assignments/service-names-port-numbers): TCP 9339 `gnmi-gnoi`.
- [RFC 7951 §4, §6.1](https://www.rfc-editor.org/rfc/rfc7951): module-qualified member names; 64-bit numbers as strings.
- [RFC 6241 §7.2, §8.4](https://www.rfc-editor.org/rfc/rfc6241): NETCONF `<edit-config>` operations; confirmed commit, default timeout 600 seconds. [RFC 6242](https://www.rfc-editor.org/rfc/rfc6242): NETCONF over SSH, port 830. [RFC 8040](https://www.rfc-editor.org/rfc/rfc8040): RESTCONF.
- [RFC 2863](https://www.rfc-editor.org/rfc/rfc2863): `ifInOctets` (Counter32) and `ifHCInOctets` (Counter64).
