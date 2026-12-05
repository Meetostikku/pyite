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

## Configuration and state

The tree holds two kinds of value, and keeping them apart is half of automation:

- **Configuration** is what you asked for: the interface should be enabled, its address should be
  10.0.0.1/31, the routing session should peer with 10.0.0.2.
- **State** is what is actually true right now: the interface is down, the session is
  establishing, 1,834,221 bytes have arrived. You can read state but never set it.

In the tree above, `admin-state` is configuration and `oper-state` and `in-octets` are state. A
check that a change worked compares the two: you set `admin-state` to enable, and then you wait for
`oper-state` to say up.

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
