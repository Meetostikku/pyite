# Configuration analysis: what Batfish answers without touching a router

## Before you start

Read `ntest-primer` first: tests, intent against configuration, pre and post checks, and a twin. This
lesson adds a different kind of tool to that picture and compares it with them.

**What this lesson is, plainly.** It is a reading only. The labs in this module don't run Batfish: it is
not in PYITE's images, and nothing in the labs starts it or asks it anything. The examples below are
adapted from Batfish's own documentation and set in this lesson's small network, so you can see what the
tool does and decide whether your own network needs it.

## The big picture

Every test in `ntest-primer` asks a running network a question: the real one, or a twin. That has a
cost. Something has to run, the answer is only about the packets you actually sent, and a ping proves one
path for one packet at one moment.

**Configuration analysis** works the other way round. It reads the configuration files, builds a model
of what each router would do with them, and computes from the model what the whole network would do:
which sessions would come up, which routes each router would install, and what would happen to any
packet you can describe. No router runs. The question "can anything in 10.0.0.0/8 reach r3's web server
on port 443?" is answered for every packet that fits it, not for the one you happened to send.

Batfish is the best-known open-source tool of this kind. Its project describes it as "an open source
network configuration analysis tool" that "finds errors and guarantees the correctness of planned or
current network configurations". "Planned" is the important word for this module: you can analyse the
configuration a change *will* produce, before it goes anywhere.

```mermaid
flowchart LR
  C["configuration files<br/>(a snapshot)"] --> P["parse each file"]
  P --> M["vendor-independent<br/>model per device"]
  M --> D["compute the data plane:<br/>sessions, routes, forwarding"]
  D --> Q["questions:<br/>sessions, routes, filters,<br/>reachability, differences"]
```

## Concepts for this lesson

- **Configuration analysis.** Finding errors by reasoning about configuration files, without running
  the devices they are for.
- **Snapshot.** In Batfish, a folder of configuration files (and some optional extra data) that
  describes the network at one moment, or as it would be after a change. Not the same as the primer's
  snapshot of live state, though the idea is close: one saved picture of the network.
- **Model.** Batfish's own description of each device, in one vendor-independent form, built by parsing
  its configuration.
- **Data plane.** What the routers would actually forward: the routing and forwarding tables that the
  configured protocols produce. Batfish computes it from the model.
- **Flow.** A description of packets by their header fields: source and destination address, protocol,
  ports. "TCP from 10.1.0.0/24 to 10.255.0.3 port 443" is a set of flows.
- **Question.** One kind of analysis Batfish can run on a snapshot, such as "which BGP sessions would
  come up?". Each answer is a table.

## How Batfish works

A research paper listed on Batfish's project site, "A General Approach to Network Configuration
Analysis" (2015), puts the method in one phrase: "faithfully deriving and then analyzing the data plane". The steps:

1. **Parse.** Each configuration file is read by a parser for its vendor's syntax. Batfish's README lists
   the platforms it fully supports; FRR (FRRouting), Cumulus, SONiC, Juniper, Arista, several Cisco
   operating systems, Nokia and Palo Alto Networks are among them.
2. **Model.** The parsed configuration becomes one vendor-independent model per device: interfaces and
   their addresses, routing processes, route maps, access lists. From here on, a Juniper router and an
   FRR router are described the same way.
3. **Compute the data plane.** Batfish works out what the configured routing protocols would do together:
   which BGP and Open Shortest Path First (OSPF) neighbours would form, what each router would learn, and
   which routes would win. The result is every router's routing and forwarding table, as the
   configuration would produce them.
4. **Answer questions.** Each question reads the model or the data plane and returns a table.

It is a program written mostly in Java, it runs as a service, and you talk to it from Python with a
client library, pybatfish. Both are released under the Apache License 2.0. The README shows it running
from one container image, `batfish/allinone`, and gives its system requirements: for the example
notebooks, a dual-core processor and 8 GB of memory; for production networks, a quad-core processor
and 32 GB.

The README is emphatic that Batfish "does NOT require direct access to network devices": the core analysis
needs only the configurations, optionally with extra data such as external BGP routes or the physical links reported by the Link Layer
Discovery Protocol (LLDP).

```show
title: From files to answers
text: Step through what Batfish does with a snapshot of three routers' configurations.
simplifies: Three files and one question; the parsers, the model and the data-plane computation are one step each.
stage:
  nodes:
    files: {at: [60, 160], icon: "🗂", label: "snapshot: configs/"}
    bf: {at: [420, 160], icon: "🐟", label: Batfish service}
    py: {at: [420, 20], icon: "🐍", label: pybatfish}
    ans: {at: [780, 160], icon: "📋", label: answer table}
  links: [files-bf, py-bf, bf-ans]
tables:
  "Batfish has":
    columns: [stage, result]
    rows: []
simulate:
  - caption: pybatfish uploads the snapshot folder, with one configuration file per router. No router is contacted.
    send: [{from: files, to: bf, label: "r1, r2, r3 files", color: "#1c7ed6"}]
  - caption: Batfish parses each file with its vendor's parser and records anything it could not understand.
    tables: {"Batfish has": {set: [[parsed, "3 files"]]}}
  - caption: It builds one vendor-independent model per router, then computes the sessions, routes and forwarding the three models produce together.
    tables: {"Batfish has": {set: [[model, "3 devices"], ["data plane", "routes and forwarding per router"]]}}
  - caption: pybatfish asks a question, here which BGP sessions would come up.
    send: [{from: py, to: bf, label: "bgpSessionStatus", color: "#1c7ed6"}]
  - caption: "The answer comes back as a table, one row per session. Everything in it was computed from the files alone."
    send: [{from: bf, to: ans, label: "table", color: "#c2255c"}]
```

## A snapshot and a session

The input is a folder. Batfish's documentation shows the layout: a top folder for the snapshot, with a
`configs/` folder of device configuration files inside it, and an optional `batfish/` folder for data
that isn't a device configuration.

```text
snapshot-before/
├── configs/
│   ├── r1.cfg
│   ├── r2.cfg
│   └── r3.cfg
└── batfish/          (optional: extra data that isn't a configuration)
```

A Python script talks to the service like this (adapted from the documentation's example; the names are
this lesson's):

```python
from pybatfish.client.session import Session

bf = Session(host="localhost")
bf.set_network("lesson-net")
bf.init_snapshot("snapshot-before", name="before", overwrite=True)
```

- `Session(host="localhost")` connects to the Batfish service, here on the same machine.
- `set_network("lesson-net")` names the network the snapshots belong to; one network has many snapshots.
- `init_snapshot(folder, name=…, overwrite=True)` uploads the folder, gives the snapshot a name, and
  replaces any earlier snapshot of that name. Parsing and modelling happen now.

Every question is then a call on `bf.q`, and `.answer().frame()` returns its table as a pandas data
frame, which Python can filter and test like any table.

## First question: did it understand the files?

Analysis of a file the tool misread is worse than none, so the first questions are about the input
itself. Batfish's documentation lists three:

| Question | What it returns |
|---|---|
| `fileParseStatus` | each file, whether it parsed, and which devices it describes |
| `parseWarning` | lines the parser warned about, with the file and line |
| `initIssues` | problems found while building the snapshot, per device |

A line Batfish could not parse is a line it is not modelling. If that line is the route map your change
is about, every later answer is about a different network from yours. So a test suite built on Batfish
starts the way the primer's generated suite does: with a test of its own input, here "every file parsed,
and no warnings on the lines we care about".

```show
title: One line it didn't understand
text: r2's file has a line the parser doesn't support. Watch what that does to a later answer.
simplifies: One file, one unparsed line and one later question; the real warning text depends on the parser.
stage:
  nodes:
    f: {at: [80, 160], icon: "📄", label: r2.cfg}
    bf: {at: [440, 160], icon: "🐟", label: Batfish}
    pw: {at: [800, 40], icon: "⚠", label: parseWarning}
    q: {at: [800, 280], icon: "📋", label: later answers}
  links: [f-bf, bf-pw, bf-q]
tables:
  "r2's model":
    columns: [line in the file, in the model]
    rows: []
simulate:
  - caption: Batfish parses r2's file. Most lines are understood and go into the model.
    send: [{from: f, to: bf, label: "r2.cfg", color: "#1c7ed6"}]
    tables: {"r2's model": {set: [["interfaces, addresses", "yes"], ["BGP neighbours", "yes"]]}}
  - caption: One line, the outbound route map the change is about, uses a form the parser doesn't support. It is left out of the model and reported.
    tables: {"r2's model": {set: [["route map TO-R1", "no (warning)"]]}}
    send: [{from: bf, to: pw, label: "1 warning", color: "#e8590c"}]
    ports: {pw:bf: {text: r2 line 41, tone: warn}}
  - caption: "A later question about what r1 learns answers for an r2 with no outbound route map: a different network from the real one. The input test is what makes you look at the warning first."
    send: [{from: bf, to: q, label: "about another r2", color: "#c92a2a"}]
```

```quiz
question: "parseWarning lists one line on r2, inside the route map your change edits. differentialReachability shows no differences. What do you conclude?"
choices:
  - text: "Nothing yet: the line the change is about isn't in Batfish's model, so the empty diff says nothing about it"
    correct: true
    why: "Batfish answers for the network it modelled. A line it couldn't parse is missing from both snapshots, so a change to it can't show up as a difference."
  - text: "That the change is safe, because the diff is empty"
    why: "The diff compared two models that both lack the edited line; the change was never analysed."
  - text: "That the router will also refuse the line"
    why: "A parser warning is about Batfish's support for that syntax, not about whether the router accepts it."
```

## Questions about the configuration itself

Some mistakes are visible in the configuration alone, before any protocol runs.

| Question | Finds |
|---|---|
| `undefinedReferences` | a name used but never defined: a route map that calls a prefix list nobody wrote |
| `unusedStructures` | things defined but never used, such as access lists and route maps |
| `nodeProperties`, `interfaceProperties` | settings per device and per interface, to compare with a standard |
| `bgpPeerConfiguration` | every BGP neighbour as configured |

The first is the classic. A route map on r2 says `match ip address prefix-list CUSTOMERS`, and the list
was saved as `CUSTOMER`. The router may well accept that without a complaint. Batfish lists it as an
undefined reference, from the text, before anyone applies it.

```show
title: A typo that the router accepts
text: r2's route map refers to a prefix list by a name that doesn't exist. Batfish reads the file.
simplifies: One file and one reference; how a router treats a missing list differs between vendors and is left out.
stage:
  nodes:
    f: {at: [80, 160], icon: "📄", label: r2.cfg}
    bf: {at: [440, 160], icon: "🐟", label: Batfish}
    rep: {at: [800, 160], icon: "📋", label: undefinedReferences}
  links: [f-bf, bf-rep]
tables:
  "r2.cfg, as Batfish reads it":
    columns: [structure, kind, status]
    rows:
      - [CUSTOMER, prefix list, defined]
      - [TO-R1, route map, defined]
simulate:
  - caption: The snapshot holds r2's file. Its route map TO-R1 matches a prefix list called CUSTOMERS.
    send: [{from: f, to: bf, label: "r2.cfg", color: "#1c7ed6"}]
  - caption: Batfish records every structure the file defines and every reference to one. CUSTOMERS is referenced; only CUSTOMER is defined.
    tables: {"r2.cfg, as Batfish reads it": {set: [[CUSTOMERS, prefix list, "referenced, not defined"], [CUSTOMER, prefix list, "defined, never used"]]}}
  - caption: "undefinedReferences lists CUSTOMERS on r2 and unusedStructures lists CUSTOMER: two rows that point at the same typo, found from the text before anyone applied it."
    send: [{from: bf, to: rep, label: "1 undefined", color: "#c92a2a"}]
    ports: {rep:bf: {text: r2 CUSTOMERS, tone: bad}}
```

## Questions about sessions

Two questions cover BGP sessions, and the difference between them is worth knowing.

- **`bgpSessionCompatibility`** checks each configured session against the other side's configuration:
  do the addresses and AS numbers on the two routers point at each other? Its answer gives each
  session a status. `UNIQUE_MATCH` means a point-to-point session "has exactly one compatible remote
  peer"; `HALF_OPEN` means it "has no compatible remote peers"; `UNKNOWN_REMOTE` means "the configured
  remote IP is not present in the network".
- **`bgpSessionStatus`** goes one step further and says whether each session would actually come up.
  `ESTABLISHED` means the two sides are "compatible and are expected to come up"; `NOT_COMPATIBLE`
  means "one or both peers are misconfigured"; and `NOT_ESTABLISHED` means "configured compatibly but
  will not come up because peers cannot reach each other", for example because an access list blocks
  them.

That last status is the one a configuration test can never find: both routers' lines are right, and a
filter somewhere else stops the session. It is the primer's intent test ("is the session Established?"),
answered from the files.

```show
title: Three sessions, three answers
text: r1 peers with r2 and with r3, and r2 peers with r3. Each pair has a different problem, or none.
simplifies: Three sessions and the status Batfish gives each; the configuration lines behind them are in the captions.
stage:
  nodes:
    r1: {at: [100, 260], kind: router}
    r2: {at: [440, 40], kind: router}
    r3: {at: [780, 260], kind: router}
  links: [r1-r2, r1-r3, r2-r3]
tables:
  "bgpSessionStatus":
    columns: [session, status]
    rows: []
simulate:
  - caption: r1 and r2 name each other's addresses and AS numbers correctly, and nothing blocks them.
    ports: {r1:r2: {text: ESTABLISHED, tone: ok}}
    tables: {"bgpSessionStatus": {set: [["r1 to r2", ESTABLISHED]]}}
  - caption: r3's configuration gives the wrong AS number for r1. The two sides don't match.
    ports: {r1:r3: {text: NOT_COMPATIBLE, tone: bad}}
    tables: {"bgpSessionStatus": {set: [["r1 to r3", NOT_COMPATIBLE]]}}
  - caption: r2 and r3 match, but an inbound access list on r3 drops TCP port 179 from r2's address. The session can't come up.
    send: [{from: r2, to: r3, label: "TCP 179", color: "#1c7ed6", drop: "inbound ACL"}]
    ports: {r2:r3: {text: NOT_ESTABLISHED, tone: warn}}
    tables: {"bgpSessionStatus": {set: [["r2 to r3", NOT_ESTABLISHED]]}}
  - caption: "One session would come up, one is misconfigured, and one is blocked by a filter that has nothing to do with BGP's own lines. All three were found without starting a router."
```

## Questions about traffic: every packet, not one

Here is the part a running network can't easily give you. A ping or a traceroute tests one packet. The
documentation's forwarding notebook makes the point: by hand, "only some of the source-destination pairs
and some of the packets can be feasibly tested".

- **`traceroute`** traces "all paths taken by a specified flow": one flow you describe, through the
  computed forwarding tables, hop by hop, with the filter or route that decided each hop.
- **`reachability`** searches a whole space of flows. The notebook puts it plainly: it "performs an
  *exhaustive* search, considering every possible flow". You give it a set of flows (any source in
  10.0.0.0/8, to r3's loopback, Domain Name System (DNS) traffic) and what to look for (flows that
  succeed, or flows that fail), and it returns examples of every kind it finds.

The strength is in an empty answer. Ask for every flow in the set that *fails*, and if the answer has
zero rows, that is not "we didn't see one fail": it is the guarantee that none can, given these
configurations. The notebook's own words for its example are that zero flows "guarantees" the
destination is reachable from everywhere in the part of the network it searched.

Each trace ends with a disposition, the flow's fate. The documentation's example traces end in values
such as `ACCEPTED` at the destination, `DENIED_IN` at an inbound access list named in the trace, and
`NO_ROUTE` where a router had nowhere to send the packet.

## Questions about filters

Access Control Lists (ACLs) and firewall rules get their own questions, because their mistakes are
quiet: the filter works, just not the way it reads.

| Question | Returns |
|---|---|
| `filterLineReachability` | "unreachable lines in filters": lines no packet can ever reach, usually because an earlier line already matches everything they would |
| `searchFilters` | flows for which a filter takes a given action, such as every flow it denies in a range |
| `testFilters` | how one flow is processed by a filter, line by line |

`filterLineReachability` finds the shadowed line, a mistake that reviews miss because each line is right
on its own. An access list on r3 permits `10.1.0.0/16` on line 10 and denies `10.1.5.0/24` on line 20.
The deny never matches anything: every packet it would catch was already permitted by line 10.

```show
title: A line no packet reaches
text: r3's inbound ACL, read the way the router reads it, top line first.
simplifies: Two lines and two example packets; the real question checks every packet at once.
stage:
  nodes:
    h1: {at: [80, 60], kind: host, label: 10.1.5.9}
    h2: {at: [80, 260], kind: host, label: 10.1.7.4}
    r3: {at: [480, 160], kind: router, label: r3 ACL in}
    srv: {at: [840, 160], kind: host, label: server}
  links: [h1-r3, h2-r3, r3-srv]
tables:
  "r3 ACL":
    columns: [line, rule, matched by]
    rows:
      - [10, "permit 10.1.0.0/16", "-"]
      - [20, "deny 10.1.5.0/24", "-"]
simulate:
  - caption: A packet from 10.1.7.4 matches line 10 and is permitted, as intended.
    send: [{path: [h2, r3, srv], label: "from 10.1.7.4", color: "#e8590c"}]
    tables: {"r3 ACL": {set: [[10, "permit 10.1.0.0/16", "10.1.7.4"]]}}
  - caption: A packet from 10.1.5.9 was meant to hit line 20's deny. But line 10 matches it first, and the first match wins, so it is permitted too.
    send: [{path: [h1, r3, srv], label: "from 10.1.5.9", color: "#e8590c"}]
    tables: {"r3 ACL": {set: [[10, "permit 10.1.0.0/16", "10.1.7.4, 10.1.5.9"]]}}
  - caption: "No packet can ever reach line 20. filterLineReachability reports it as unreachable, blocked by line 10, which is the review comment nobody made."
    tables: {"r3 ACL": {set: [[20, "deny 10.1.5.0/24", "never (unreachable)"]]}}
    ports: {r3:h1: {text: line 20 dead, tone: bad}}
```

```quiz
question: "filterLineReachability reports line 20 of r3's ACL, deny 10.1.5.0/24, as unreachable because of line 10, permit 10.1.0.0/16. What is the fix if 10.1.5.0/24 really must be denied?"
choices:
  - text: "Move the deny above the permit, so packets from 10.1.5.0/24 meet it first"
    correct: true
    why: "The first matching line wins. With the more specific deny first, 10.1.5.0/24 is denied and the rest of 10.1.0.0/16 is still permitted by the next line."
  - text: "Delete line 20, since it does nothing"
    why: "It does nothing now, but it says what was meant. Deleting it keeps 10.1.5.0/24 permitted, which is the bug."
  - text: "Nothing: the router reads the most specific line first"
    why: "An ACL is read top line first and the first match wins, which is exactly why line 20 is never reached."
```

## Before and after: differential questions

The primer's post-check compared two snapshots of live state. Batfish can do the same with two snapshots
of configuration, *before* the change is applied: one of the network as it is, one as it will be. Most
questions take both, with `snapshot=` for the new one and `reference_snapshot=` for the old, and answer
with the differences. Two questions exist only in this form:

- **`differentialReachability`** returns the flows that succeed in one snapshot but not in the other.
- **`compareFilters`** returns pairs of lines, one from each version of a filter, that "match the same
  flow(s) but treat them differently".

Run on the primer's story, where r2's new outbound filter allowed only the customer prefix:

```python
bf.init_snapshot("snapshot-before", name="before", overwrite=True)
bf.init_snapshot("snapshot-after", name="after", overwrite=True)
diff = bf.q.differentialReachability().answer(snapshot="after", reference_snapshot="before").frame()
```

- The two `init_snapshot` calls upload the configuration as it is now and as the change would leave it.
- `differentialReachability()` with no arguments compares every flow the two snapshots treat differently.
- `answer(snapshot="after", reference_snapshot="before")` says which is new and which is the reference.

The answer would list flows from r1 towards r3's loopback that succeed before and fail after. That is the
lost route, found from the files, before r2 was touched.

Batfish can also break the network on purpose in its model. `fork_snapshot` copies a snapshot and
deactivates nodes or interfaces in the copy (its parameters are `deactivate_nodes` and
`deactivate_interfaces`), so "what if the r1 to r2 link fails?" is one more pair of snapshots to compare.

```show
title: The filter change, caught from the files
text: Two snapshots of configuration, before and after r2's new outbound filter, compared by Batfish.
simplifies: One question and one lost flow; Batfish's answer has one row per kind of flow that differs, shown here as one.
stage:
  nodes:
    before: {at: [80, 60], icon: "🗂", label: "snapshot: before"}
    after: {at: [80, 260], icon: "🗂", label: "snapshot: after"}
    bf: {at: [460, 160], icon: "🐟", label: Batfish}
    gate: {at: [840, 160], icon: "🚦", label: pipeline gate}
  links: [before-bf, after-bf, bf-gate]
tables:
  "differentialReachability":
    columns: [flow, before, after]
    rows: []
simulate:
  - caption: The pipeline renders r2's configuration with the change and uploads both versions as two snapshots.
    send: [{from: before, to: bf, label: "as it is", color: "#1c7ed6"}, {from: after, to: bf, label: "with the change", color: "#1c7ed6"}]
  - caption: Batfish computes the data plane of each, then searches for flows whose fate differs.
  - caption: Flows from r1 to r3's loopback are delivered before the change and have no route after it.
    tables: {"differentialReachability": {set: [["r1 to 10.255.0.3", ACCEPTED, NO_ROUTE]]}}
  - caption: "A test on that answer fails, and the gate stops the change before any router is touched."
    send: [{from: bf, to: gate, label: "1 flow lost", color: "#c92a2a"}]
    ports: {gate:bf: {text: closed, tone: bad}}
```

## Batfish answers in pytest

pybatfish ships assert helpers "for writing network tests", and they fit straight into pytest: each
raises an exception when its check fails, which pytest reports as a failed test. Some of them, by their
names: `assert_no_undefined_references`, `assert_no_incompatible_bgp_sessions`,
`assert_no_unestablished_bgp_sessions`, `assert_filter_denies`, `assert_flows_succeed`. A sketch, with
the session as a pytest fixture:

```python
def test_no_undefined_references(bf):
    bf.asserts.assert_no_undefined_references()

def test_every_bgp_session_comes_up(bf):
    bf.asserts.assert_no_incompatible_bgp_sessions()
    bf.asserts.assert_no_unestablished_bgp_sessions()
```

- `bf` is a fixture that returns a `Session` with the change's snapshot already loaded.
- Each `assert_…` call runs one question and raises if the answer has rows it shouldn't.

That is the place configuration analysis takes in the pipeline from the primer: after the unit tests,
before the twin. It needs no running network, so it is cheaper than the twin, and it reasons about every
packet, so it catches what a few pings would miss.

```quiz
question: "A reachability question searches every TCP flow from 10.1.0.0/16 to r3's server on port 443 for ones that fail, and returns zero rows. What does that tell you?"
choices:
  - text: "That, as configured, no flow in that set fails: the search considered every one of them"
    correct: true
    why: "Reachability is an exhaustive search over the flows you describe, so an empty answer for failures is a guarantee about the modelled network, not a sample."
  - text: "That the few packets Batfish sent all arrived"
    why: "Batfish sends no packets. It computes the fate of every flow in the set from the model of the configurations."
  - text: "Nothing, because zero rows means the question failed to run"
    why: "An empty table is a real answer. A question that couldn't run would report an error, and the input questions would show unparsed files."
```

## What it can't prove

Configuration analysis is strong exactly where a twin is weak, and the other way round.

- **It models the software; it doesn't run it.** If the real router's software has a bug, or treats
  some setting differently from Batfish's model of it, the analysis is about a slightly different
  router. A twin runs the real software, so it catches those.
- **It knows only what it parsed.** Unsupported lines show up as parse warnings and are left out of the
  model. Check the input questions first, every time.
- **It knows only what is in the snapshot.** External peers send routes Batfish doesn't have unless you
  supply them as extra data. And if the snapshot is your *intended* configuration, drift on the real
  routers is invisible, as it is to the twin.
- **Nothing about hardware, load or timing.** Like the twin, it has no optics, no queues and no clock.

| | Configuration analysis (Batfish) | Twin | Checks on the real network |
|---|---|---|---|
| needs | the configuration files | a copy of the network running | the network |
| tests the real software | no, a model of it | yes | yes |
| packets covered | every flow in the question | the ones you send | the ones you send |
| finds drift on the real routers | only if given their live configurations | no | yes |
| when in the pipeline | before the twin | before the change | before and after the change |

So it adds a layer, it doesn't replace one. A team that has it runs it right after the unit tests; the
twin and the real network's own checks stay.

```quiz
question: "Batfish says every BGP session in the after-snapshot is ESTABLISHED. On the twin, one session stays down. Which is more likely to be right about the real network, and why?"
choices:
  - text: "The twin, because it runs the real software; Batfish's model may differ from how that software treats some setting, or may not have parsed a line"
    correct: true
    why: "Analysis reasons over a model of the configuration. When a running copy of the real software disagrees, check Batfish's parse warnings and the model for the session's lines."
  - text: "Batfish, because it is exhaustive"
    why: "It is exhaustive over its model. It can't be more right than the model is about how the real software behaves."
  - text: "Neither, because they can never disagree"
    why: "They work in different ways, so they can, and a disagreement is a useful finding about one of them."
```

## Why the labs don't run it

Three reasons, stated so you can judge them for your own network. Batfish's own requirements start at
8 GB of memory for its example notebooks, while each lab in this module is kept under about 2.5 GiB for
the whole lab, routers included. Its image would be fetched from the internet, and PYITE's labs run with
nothing fetched at lab time unless it is pinned into an image when PYITE is built; adding it is a
separate decision. And the module's labs teach the tests that need no extra service (pytest, Nornir,
the source of truth and a twin), which every network can use. Configuration analysis is the next layer
up, and this lesson is how you'd recognise when you need it: many devices, many filters, and changes
whose effect on "every packet" matters more than on the few you can test by hand.

## Check your understanding

1. Name one question a configuration analysis tool can answer that a ping can't, and say why.

   <details class="deeper"><summary>Answer</summary>

   "Does any flow from 10.1.0.0/16 to the server on port 443 fail?" A ping tests one packet; a
   reachability question considers every flow in the set, so an empty answer is a guarantee for the
   configurations as written.

   </details>

2. Why are `fileParseStatus` and `parseWarning` the first questions, every time?

   <details class="deeper"><summary>Answer</summary>

   A line Batfish didn't parse isn't in its model, so every later answer could be about a different
   network. The input has to be checked before the answers are trusted.

   </details>

3. A session is configured correctly on both routers but `bgpSessionStatus` says `NOT_ESTABLISHED`. Where
   do you look?

   <details class="deeper"><summary>Answer</summary>

   At what stops the two routers reaching each other: a filter, such as an access list that drops TCP
   port 179, or a missing route between the session's addresses. The BGP lines themselves are compatible.

   </details>

4. What does a differential question compare, and why is that useful in a pipeline?

   <details class="deeper"><summary>Answer</summary>

   Two snapshots: the configuration as it is and as the change would leave it. The differences, such as
   flows that succeed before and fail after, show the change's effect before it is applied anywhere.

   </details>

5. Name one thing a twin can catch that Batfish can't, and one the other way round.

   <details class="deeper"><summary>Answer</summary>

   The twin runs the real software, so it catches behaviour the model gets wrong or lines that didn't
   parse. Batfish considers every flow, so it catches a failure in a packet nobody thought to send on
   the twin.

   </details>

## Where you'll see this

- `ntest-primer`: unit, integration, pre and post checks, intent tests and the twin that this lesson
  compares with.
- `ntest-check-prepost` and `ntest-check-intent`: the pytest suites that would hold Batfish's assert
  helpers, if a network adds them.
- `ntest-check-twin`: the running copy that catches what a model can miss.
- `cicd-validate`: the pipeline stage where configuration analysis would sit, after the render and
  before the twin.

## Reference

- [Batfish project site](https://batfish.org/): "An open source network configuration analysis tool" that "finds errors and guarantees the correctness of planned or current network configurations"; tutorials on ACLs, forwarding, failures and routing; the publications list (the big picture, how Batfish works).
- [Batfish on GitHub, README](https://github.com/batfish/batfish): "complete models of network behavior from device configurations"; "does NOT require direct access to network devices"; extra data (external BGP routes, LLDP or CDP topology); supported platforms including FRR, Cumulus, SONiC, Juniper, Arista, Cisco, Nokia, Palo Alto Networks; the `batfish/allinone` image; system requirements (8 GB for the example notebooks, 32 GB for production networks); the Apache License 2.0; the repository's languages, mostly Java (how Batfish works, why the labs don't run it).
- [pybatfish on GitHub](https://github.com/batfish/pybatfish): the Python client, Apache-2.0; [`pybatfish/client/asserts.py`](https://github.com/batfish/pybatfish/blob/master/pybatfish/client/asserts.py): "Utility assert functions for writing network tests", each raising on failure, and the names quoted; [`session.py`](https://github.com/batfish/pybatfish/blob/master/pybatfish/client/session.py): `fork_snapshot` with `deactivate_nodes` and `deactivate_interfaces` (Batfish answers in pytest, differential questions).
- Fogel et al., [A General Approach to Network Configuration Analysis](https://www.usenix.org/conference/nsdi15/technical-sessions/presentation/fogel), USENIX NSDI 2015: "faithfully deriving and then analyzing the data plane" (how Batfish works).
- [Batfish documentation: Interacting with the Batfish service](https://batfish.readthedocs.io/en/latest/notebooks/interacting.html): `Session(host=…)`, `set_network`, `init_snapshot` with `name` and `overwrite`, the snapshot folder layout with `configs/` and `batfish/` (a snapshot and a session).
- [pybatfish: Snapshot input questions](https://pybatfish.readthedocs.io/en/latest/notebooks/snapshot.html): `initIssues`, `fileParseStatus`, `parseWarning` (did it understand the files).
- [pybatfish: Configuration properties](https://pybatfish.readthedocs.io/en/latest/notebooks/configProperties.html): `undefinedReferences`, `unusedStructures`, `nodeProperties`, `interfaceProperties`, `bgpPeerConfiguration` (questions about the configuration).
- [pybatfish: Routing protocol sessions and policies](https://pybatfish.readthedocs.io/en/latest/notebooks/routingProtocols.html): `bgpSessionCompatibility` and its statuses (`UNIQUE_MATCH`, `HALF_OPEN`, `UNKNOWN_REMOTE`), `bgpSessionStatus` and its statuses (`ESTABLISHED`, `NOT_COMPATIBLE`, `NOT_ESTABLISHED`), quoted (questions about sessions).
- [pybatfish: Packet forwarding](https://pybatfish.readthedocs.io/en/latest/notebooks/forwarding.html): `traceroute` and `reachability`; the dispositions in its example traces (questions about traffic).
- [Batfish documentation: Introduction to forwarding analysis](https://batfish.readthedocs.io/en/latest/notebooks/linked/introduction-to-forwarding-analysis.html): "only some of the source-destination pairs and some of the packets can be feasibly tested"; "an *exhaustive* search, considering every possible flow"; zero flows as a guarantee (questions about traffic).
- [pybatfish: Access-lists and firewall rules](https://pybatfish.readthedocs.io/en/latest/notebooks/filters.html): `filterLineReachability` ("unreachable lines in filters"), `searchFilters`, `testFilters`; lines that never match because they are "shadowed by prior lines" (questions about filters).
- [FRR documentation: Filtering](https://docs.frrouting.org/en/latest/filter.html): entries matched from the smallest sequence number up, and "The matching will stop once any rule has been applied" (the first match wins, questions about filters).
- [pybatfish: Differential questions](https://pybatfish.readthedocs.io/en/latest/notebooks/differentialQuestions.html): `snapshot=` and `reference_snapshot=`, `differentialReachability`, `compareFilters` "match the same flow(s) but treat them differently" (before and after).
- [Batfish documentation: Introduction to forwarding change validation](https://batfish.readthedocs.io/en/latest/notebooks/linked/introduction-to-forwarding-change-validation.html): validating forwarding changes "*before* you deploy them" with two snapshots (before and after).
