# Network automation basics

## Introduction

**What it is.** Ten routers can be run by hand. A thousand can't: every change typed a thousand times, every check
read off a thousand screens, and one typo away from an outage. Automation means letting programs do
that work. This module shows how a modern router is built to be driven by programs. This lesson
comes first. It explains the ideas without commands; the labs then show each one live.

**Where the area's story left off.** `py-primer` told why automation exists and where Python fits: a
program logs in, asks, reads the answer and reports, the same way every time. This module is the
router's side of that story. It asks what a router has to offer so that a program can configure it,
read it and watch it without parsing text laid out for people.

**Where it came from.** The answer grew out of a complaint. In 2002 network operators told the
Internet Architecture Board that configuring routers through scripts and the Command-Line Interface
(CLI) was troublesome, and listed what they needed instead. That story is told with a card in the
first Part, right after this Introduction, because it is also the reason screen-scraping breaks.

The Network Configuration (NETCONF) and YANG standards that followed have named authors, several of them from router vendors. The NETCONF
working group was started in April 2003
([IETF Datatracker, NETCONF history](https://datatracker.ietf.org/wg/netconf/history/)). Its first
protocol document, RFC 4741, was edited by Rob Enns of Juniper Networks. YANG's RFC 6020 was edited
by Martin Bjorklund of Tail-f Systems, and it names five people who contributed significantly to the
first YANG document: Andy Bierman (Brocade), Balazs Lengyel and David Partain (Ericsson), Juergen
Schoenwaelder (Jacobs University Bremen) and Phil Shafer (Juniper Networks)
([RFC 6020 §16](https://www.rfc-editor.org/rfc/rfc6020.html#section-16)). Schoenwaelder is also the
author of RFC 3535, the workshop report, so one person links the operators' complaint to the
standard that answered it. YANG's home, the NETCONF Data Modeling Language working group, was
started in April 2008
([IETF Datatracker, netmod history](https://datatracker.ietf.org/wg/netmod/history/)).

**Where it's used today.** Large operators run these ideas in production. In a 2018 talk at the
North American Network Operators' Group (NANOG 73) titled "SNMP is dead" (the Simple Network Management Protocol, the older polling tool), Google engineers said they
had deployed streaming telemetry in production to monitor devices from multiple vendors
([Lebsack and Shakir, NANOG 73, 2018](https://research.google/pubs/pub47773/)). The router in
these labs, SR Linux, was designed from the ground up with YANG data modeling in a central role,
Nokia says ([Learn SR Linux: SR Linux and YANG](https://learn.srlinux.dev/yang/)).

**Where this lesson fits.** This is the first lesson of the module *Model-driven operations and
telemetry*, the second Automation module after `py-primer` and the Python labs. Each idea here has a
reading lesson that goes deeper and a lab that shows it live: `auto-reading-yang-datastores` and
`auto-yang`, `auto-reading-gnmi-telemetry`, `auto-gnmi` and `auto-telemetry`, then
`auto-reading-config-as-code` and `auto-config-as-code`. `auto-troubleshooting` closes the module.

## Before you start

This lesson assumes you know that a router has interfaces with addresses, and what it is like to log
in to a device and type commands. It helps to have written a short script, but nothing here depends
on it. The examples come from SR Linux, the Nokia router operating system the labs run.

## Why typing and reading the screen breaks

The first automation tools did what a person does: log in, type a command into the Command-Line
Interface (CLI), and read the text that comes back. Reading text meant for humans is called
**screen-scraping**. `py-primer` shows why reading text laid out for people breaks: a column shifts or
an upgrade changes a word, and the script quietly reads the wrong value. For a router, two more
problems matter here:

- Changes are typed a line at a time. If line 12 of 20 fails, the router is left half-changed, and
  the script has to work out what to undo.
- To notice a change, the script has to ask again and compare, over and over.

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

This is not a new complaint. `py-net-netconf` tells the story of the 2002 workshop of the Internet
Architecture Board where operators made it, about the Simple Network Management Protocol (SNMP) and
the CLI, and the card below replays its findings. What operators asked for reads like this module's
table of contents: configuration kept apart from operational state, a whole configuration that can be
saved and restored, and changes applied as one transaction (all of it or none of it) across devices.

**The Network Configuration (NETCONF) working group was formed from those directions**, says
RFC 6244. NETCONF (RFC 4741, 2006) separated configuration from state data, and YANG (RFC 6020,
2010) gave it a language for describing that data. The rest of this lesson is the ideas that came out of that list.

```show
title: What operators told the Internet Architecture Board in 2002, and what followed
text: "The workshop's findings, then the standards that answered them (RFC 3535 §2, §3, §5; RFC 6244 §1; RFC 4741; RFC 6020)."
simplifies: Four of the report's findings; it also covers MIB modules, policy and other management tools.
stage:
  nodes:
    ops: {at: [40, 140], kind: operator, label: network operators}
    nms: {at: [260, 30], kind: server, label: SNMP manager}
    script: {at: [260, 250], icon: "📜", label: CLI script}
    router: {at: [480, 140], kind: router, label: router}
    iab: {at: [40, 380], icon: "🤝", label: IAB workshop}
    wg: {at: [480, 380], icon: "📄", label: NETCONF working group}
  links:
    - ops-nms
    - nms-router
    - ops-script
    - script-router
    - ops-iab
    - iab-wg
    - wg-router
tables:
  "RFC 3535 findings":
    columns: [topic, what operators reported]
    rows: []
  "what followed":
    columns: [year, standard]
    rows: []
simulate:
  - caption: "June 2002, Reston: SNMP works reasonably well for monitoring devices (RFC 3535 §2)."
    send: [{from: router, to: nms, label: monitoring data}]
    ports: {nms:router: {text: monitoring ok, tone: ok}}
    tables: {"RFC 3535 findings": {set: [[SNMP monitoring, works reasonably well]]}}
  - caption: "But SNMP is not widely used for configuration; routers usually can't be fully configured through it (RFC 3535 §2)."
    send: [{from: nms, to: router, label: configuration, color: "#c92a2a", drop: not fully}]
    tables: {"RFC 3535 findings": {set: [[SNMP configuration, not widely used]]}}
  - caption: "So scripts drive the CLI, and parsing its output makes that troublesome (RFC 3535 §3)."
    send:
      - {from: script, to: router, label: CLI commands}
      - {from: router, to: script, label: text output, at: 0.8}
    ports: {script:router: {text: parse output, tone: warn}}
    tables: {"RFC 3535 findings": {set: [[CLI for programs, troublesome to parse]]}}
  - caption: "Operators ask for configuration apart from state, save and restore, and transactions across devices (RFC 3535 §3)."
    send: [{from: ops, to: iab, label: "config ≠ state, transactions"}]
    tables: {"RFC 3535 findings": {set: [[asked for, "config ≠ state, transactions"]]}}
  - caption: "The NETCONF working group forms from those directions (RFC 6244 §1). RFC 4741, December 2006: NETCONF, XML, configuration separate from state."
    send:
      - {from: iab, to: wg, label: directions}
      - {from: wg, to: router, label: NETCONF (XML), at: 0.8, color: "#2b8a3e"}
    ports: {router:wg: {text: NETCONF 2006, tone: ok}}
    tables: {"what followed": {set: [["2006", "NETCONF, RFC 4741"]]}}
  - caption: "RFC 6020, October 2010: YANG, the language this lesson's data models are written in. gNMI later carries the same models."
    ports: {router:wg: {text: NETCONF + YANG, tone: ok}}
    tables: {"what followed": {set: [["2010", "YANG, RFC 6020"]]}}
```

<details class="deeper"><summary>Going deeper: why SNMP never became the configuration tool</summary>

It is worth asking why operators didn't simply use SNMP for configuration too. SNMP already ran on
every router, and it could already write values as well as read them. The workshop report, RFC 3535,
gives the reasons the operators and vendors in the room gave. None of them is "the protocol can't
write". They are all about what it was like to actually use it.

**The models weren't there.** SNMP reads and writes values described in a **Management Information
Base (MIB)**, a set of named objects for one area such as interfaces or routing. The report says
that standard MIB modules often lacked writable objects that could be used for configuration, and
that too few writable MIB modules were deployed (§2.1). It also says MIB modules and their
implementations didn't arrive in a timely manner, which forced users back to the CLI (§4). A vendor
adds a feature to its CLI first, because that is what its customers type. Writing the matching MIB
module came later, if at all, and the report even notes a disincentive for vendors to write MIB
equivalents for all their CLI commands (§4).

**You couldn't get the whole configuration back.** The report says it is usually not possible to
retrieve a complete device configuration through SNMP (§4), and that SNMP doesn't support easy
retrieval and playback of configurations (§2.1). This one matters more than it sounds. If you can't
read the whole configuration, you can't save it, compare it with yesterday's, or put it back after a
bad change. Every idea in the last Part of this lesson, configuration as code, starts with "read the
whole configuration".

**It was slow and hard to build.** Retrieving large amounts of data, such as a routing table, was
rather slow (§2.1). Vendors said SNMP instrumentation was inherently difficult to implement (§4),
and that the SNMP transactional model and protocol constraints made MIBs more complex to implement
(§2.1). Operators added that SNMP credentials and key management were considered complex (§4).

**The CLI, by contrast, had one big advantage.** A saved sequence of text commands can simply be
replayed (§2.4). That is why operators kept configuring through the CLI and kept writing scripts
against it, even though those scripts broke in the way the first card of this lesson showed.

So the operators' wish list in §3 reads as a list of everything SNMP and the CLI each got wrong.
Configuration data should be kept apart from operational state and statistics. It should be
possible to fetch configuration, state and statistics separately and compare them between devices.
Dumping and restoring a configuration is called a primitive operation operators need. Text tools
like `diff` and version control should work on configurations, so devices should not arbitrarily
reorder data such as access control lists (ACLs). Distribution of a configuration should be
separate from its activation. And configuration transactions across a number of devices would make
management simpler (§3).

The recommendations followed from that (§6). The workshop recommended that the standards body stop
forcing working groups to provide writable MIB modules, focus its resources on configuration
management, and develop XML-based device configuration. It recommended against spending resources
on HTML-based or HTTP-based configuration methods. That last point is a little ironic now: RESTCONF
(RFC 8040) later did map the same YANG models onto HTTP. The report was also clear that
SNMP would not go away: eliminating it altogether was "not an option" (§5). SNMP is still how many
networks poll counters today, which is why the telemetry Part of this lesson compares the two.

Each item on that wish list has a place in this module. Configuration apart from state is the next
Part but one. Save, restore and compare are datastores, checkpoints and drift. Transactions are
commits. You will meet every one of them on SR Linux in the labs.

</details>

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

YANG's text looks a little like a C program, with braces and semicolons, and that was a deliberate
choice. RFC 6020 says the syntax is similar to that of SMIng and to languages like C and C++, and
that this C-like syntax "was chosen specifically for its readability", because YANG values the time
of the people who read models above that of the people who write them or build its tools
([RFC 6020 §6](https://www.rfc-editor.org/rfc/rfc6020.html#section-6)). SMIng was an earlier attempt
at a new data modeling language, published as an Experimental RFC in May 2004 by Frank Strauss (TU
Braunschweig) and Juergen Schoenwaelder (International University Bremen)
([RFC 3780](https://www.rfc-editor.org/rfc/rfc3780.html)). The trade-off is that a model is easy for an
engineer to read, but a program still needs a YANG parser to turn it into a tree it can use.

On SR Linux the model comes first: the CLI is just a view of it. Everything you can show or set in
the CLI is a path in the tree, so anything a person can do, a program can do with the same paths.

<details class="deeper"><summary>Going deeper: model first or CLI first, and why it matters which</summary>

Routers reach a data model by one of two routes, and the route decides how much of the router a
program can really drive.

**CLI first.** For most of networking's history, the CLI *was* the router. Its commands were the
product, and every feature arrived as new commands. When a model is added to such a router later,
each part of the existing software has to be connected to it, one area at a time. Until an area is
connected, it can only be reached by typing. RFC 3535's complaint that MIB modules lagged the CLI
(see the fold above) is that problem one generation earlier, and FRR below shows it today.

**Model first.** SR Linux was built the other way round. Its native YANG models (`srl_nokia-*`)
cover the whole operating system, and the CLI is generated from them (`auto-yang`, implementation
notes). The CLI is then just one client of the model, like a program that uses gNMI, the network
protocol a later Part explains. Two things follow:

- There is no feature that a person can set but a program can't. If `sr_cli` can show it or set
  it, it has a path.
- The CLI's words *are* the model's names. `admin-state`, `subinterface`, `network-instance`: what
  you type in the CLI is the path you'd send over gNMI. Learning one teaches you the other, which
  is why the labs move freely between `sr_cli` and `gnmic`.

**A router in between.** This module's labs have FRRouting (FRR) twins, and FRR shows what the
middle of that journey looks like (`auto-yang`, implementation notes). Its `vtysh` shell applies
each command as you type it by default, the line-by-line behavior this lesson started with. Since
FRR 9, a management daemon, `mgmtd`, keeps the configuration of the daemons already converted to it
in YANG candidate and running datastores, with a check step and a commit step.

In FRR 10.4 those daemons are `zebra`, `staticd`, `ripd` and `ripngd`. Border Gateway Protocol (BGP)
and Open Shortest Path First (OSPF) are still configured the classic way. FRR also has no gNMI
server, no `commit confirmed` and no named checkpoints. That is why the gNMI labs here run on SR
Linux, and why `auto-yang-frr` is a useful comparison: it shows the same ideas on a router that is
only part of the way there.

When you size up a platform for automation, this is the question to ask. Not "does it have an
API?", but "is the model the source, or was it added beside the CLI, and how much of the router
does it cover so far?" On FRR 10.4 the answer for BGP is "not yet", and a script that needs BGP has
to go back to typing.

</details>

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
- **leafref**: a leaf whose value must match a leaf somewhere else. A subinterface that refers to a
  network instance that doesn't exist fails the commit, the step that puts a change into use (the
  Part on datastores explains it).
- **config false**: marks state. A program can read it but no Set can write it.
- **must** and **when**: rules across leaves ("the maximum transmission unit (MTU) must be at least the Internet Protocol (IP) MTU"), checked at
  commit.
- **augment** and **deviation**: one module adds nodes to another's tree, or a vendor declares
  where it does not follow a standard model.

Three families of models exist side by side. The **Internet Engineering Task Force (IETF)** publishes standard models as RFCs (RFC
8343 for interfaces). **OpenConfig**, written by network operators, publishes vendor-neutral models
used widely with gNMI. Every vendor also ships **native** models of its own software. SR Linux's
native models are the source of its CLI; it can also serve OpenConfig models when that is enabled.

</details>

```show
title: Reading one leaf by its path
text: "A path names one leaf of r1's tree: walk down from interface, pick one entry of the list by its key, then the leaf."
simplifies: "Three of r1's interfaces and two of ethernet-1/1's leaves; the real tree has many more."
scene:
  type: tree
  from: "auto-gnmi r1 (SR Linux), info from state and gnmic 0.49.0 get"
  nodes:
    - {id: iface, label: "interface (key: name)"}
    - {id: e11, parent: iface, label: "[name=ethernet-1/1]"}
    - {id: admin, parent: e11, label: admin-state}
    - {id: oper, parent: e11, label: oper-state}
    - {id: e12, parent: iface, label: "[name=ethernet-1/2]"}
    - {id: lo0, parent: iface, label: "[name=lo0]"}
simulate:
  - caption: "The path /interface[name=ethernet-1/1]/admin-state starts at the interface list."
    mark: {iface: {text: "/interface", tone: info}}
  - caption: "The part in brackets picks one entry of the list by its key, name. The other entries are not part of the answer."
    mark: {e11: {text: "key picks this one", tone: info}, e12: muted, lo0: muted}
  - caption: "The last step is the leaf. r1 returns a typed value, enable, with the full path, not a line of screen text."
    mark: {admin: {text: enable, tone: ok}}
  - caption: "The sibling leaf oper-state is state, not configuration: info from state on r1 shows up."
    mark: {oper: {text: "up (state)", tone: ok}}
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

<details class="deeper"><summary>Going deeper: intended, applied and derived, three kinds of value, not two</summary>

"Configuration and state" is the right first split, but operators found it wasn't quite enough. In
July 2015, three engineers from BT and Google published an Internet-Draft,
draft-openconfig-netmod-opstate, describing how OpenConfig models handle this. It was never an
IETF standard, but it split the router's values into three kinds that are still used:

- **Intended configuration**: the state the operator intends the system to be in. This is what you
  write.
- **Applied configuration**: the state the network element is actually in, meaning the
  configuration its software is really running with right now. Read-only.
- **Derived state**: values the system generates through its own interactions, which no operator
  sets directly. A negotiated duplex and a packet counter are the draft's examples.

Why split "configuration" in two? Because a change doesn't take effect the instant it is
accepted. The draft stresses asynchronous, distributed systems: a router whose software is split
into many parts, where a new value has to reach the part that uses it. For a moment, or for good
if something fails, what you asked for and what is in use differ. The draft's answer is that a
management system writes the intended value and then reads the applied value to find out whether
its change has taken effect.

**The OpenConfig pattern.** OpenConfig models build this into their tree. Each configurable area
gets two sibling containers: a `config` container with the writable leaves, and a `state` container,
`config false`, that mirrors every one of those leaves as applied values and then adds the derived
state. The draft's rule is that any configuration leaf should have a corresponding state leaf.

The draft's own example paths are `/interfaces/interface[name=ifName]/aggregation/config/...` for
what you ask for, and `.../aggregation/state/...` for what is in use. That is why OpenConfig paths
look doubled when you first see them: the same leaf name appears once under `config` and once under
`state`, on purpose. The telemetry lab mentions the OpenConfig counter path,
`/interfaces/interface[name=...]/state/counters`, which follows the same rule.

**The standards answer.** The IETF's datastore architecture (RFC 8342, 2018) cites that draft and
reaches the same three ideas by a different route. Instead of doubling the tree, it keeps one tree
and puts it in several datastores. Its glossary defines **applied configuration** as configuration
that is actively in use by a device (§3). The `<operational>` datastore holds all `config true`
and `config false` nodes, meaning the configuration actually used by the system plus system state
(§5.3). And a client can tell how much of its intended configuration is in use by checking whether
what is in `<intended>` appears in `<operational>` (§5.1.4). The two designs ask the same question,
"is what I asked for in use yet?", and they place the answer at different paths.

**What this looks like on SR Linux.** SR Linux follows the one-tree style. The same path, read from
running, gives you what you asked for, and read from state gives you what is in use plus all state.
`auto-yang` shows a sharp example of why the difference is worth reading. Disabling `ethernet-1/2`
on r1 sets r1's own `oper-state` to down, with `oper-down-reason: port-admin-disabled`. On real
hardware the laser would turn off and the far end would go down too. On the lab's container link,
r2's `oper-state` stays up (`auto-yang`, implementation notes). The configuration was the same; the
derived state depended on the hardware underneath. Only reading state tells you which world you are
in.

</details>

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

A router holds several copies of the tree, called **datastores**. These are the three SR Linux
names that the labs use:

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

<details class="deeper"><summary>Going deeper: the standard datastores and SR Linux's names</summary>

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

<details class="deeper"><summary>Going deeper: one router is a transaction, a whole network is not</summary>

A commit is all or nothing on *one* router. But many changes touch several routers at once, and RFC
3535's operators asked for configuration transactions across a number of devices (§3). How close
can you get?

The NETCONF specification, RFC 6241, answers that honestly in its Appendix E.2. Providing complete
transactional semantics across multiple devices is, in its words, prohibitively expensive. What
you *can* do is make the windows in which something fails smaller and fewer.

It starts by sorting changes into two classes:

- **Changes that may fail on some routers.** Adding a Network Time Protocol (NTP) server is the
  RFC's example. If three routers out of a hundred refuse it, the other ninety-seven are still
  better off. You recover the failed ones, report the failure, and try again later.
- **Changes that must land everywhere or nowhere.** The RFC's examples are a change to a virtual
  private network (VPN) that needs updates on several devices, and a new class-of-service
  definition. If only some routers get the new definition, later configuration that refers to it
  fails on the others. The network must either move to the new state or go back to the old one.

For the second class, the RFC describes the single-router safety steps done in parallel on every
router:

1. **Lock** the configuration on every target router, and keep the locks until every router is
   updated and the change is made permanent. Nobody else can change any of them in the middle.
2. **Upload** the change to every router and **validate** it on every router.
3. **Checkpoint** every router, so there is something to go back to.
4. **Change** the running configuration, **test**, and make it permanent.
5. If any step fails anywhere, **restore** the previous configuration on every router that was
   changed.
6. **Unlock** every router, once the change is either completely done or completely undone.

Notice what this is and isn't. Steps 1 and 2 catch most problems before anything is live: a
validation failure on router 40 stops the change before router 1 is touched. But step 5 is a
*restore*, not a true rollback. Between step 4 and step 5, some routers run the new configuration
and some the old, and traffic sees that mix. The steps shrink that window; they can't close it.

Two NETCONF details make the restore safer. A **confirmed commit** reverts by itself unless a
confirming commit arrives, 600 seconds by default (RFC 6241 §8.4.1). And if the session that issued
it is terminated for any reason before the confirm, the server must restore the configuration as it
was, unless the commit was made with `<persist>` (§8.4.1). So a controller that loses contact with a
router halfway through doesn't leave that router stranded on the new configuration. With
`<persist>`, the confirmation can come later from any session that presents the matching
`<persist-id>`, which suits a controller that may reconnect.

There is also a reason step 1 matters even on one router. NETCONF's candidate can be shared among
sessions, and a client must assume other sessions can change it at the same time unless it knows
otherwise (§8.3.1). SR Linux's CLI candidate is shared the same way by default: when it is
committed, every user's changes in it are applied (Nokia, *Configuration management*). A lock, or a
private candidate, is how you make sure the commit you send carries only your change. The reading
`auto-reading-yang-datastores` shows what goes wrong when two people share one draft.

The configuration-as-code Part of this lesson, and `auto-config-as-code`, build the same pieces on
one router: validate, commit with a timer, check, and only then confirm.

</details>

```show
title: A candidate, a commit, all or nothing
text: "A three-line change on r1, committed twice: once with a reference to an interface that doesn't exist, once fixed."
simplifies: "The diff is trimmed; r1's own reply lines are as printed."
scene:
  - {type: terminal, host: "r1 (sr_cli)", prompt: "--{ candidate }--#", from: "auto-gnmi r1, SR Linux sr_cli (throwaway run)"}
  - type: table
tables:
  "r1 datastores: lo2":
    columns: [datastore, interface lo2, network-instance default]
    rows:
      - [running, "(absent)", "no lo2 binding"]
      - [candidate, "(absent)", "no lo2 binding"]
simulate:
  - caption: "Three set lines go into the draft (the candidate): lo2 and a binding for ethernet-1/9.0. Running is not touched."
    run:
      cmd: diff
      out: |2
            network-instance default {
        +       interface ethernet-1/9.0 {
        +       }
        +   }
        +   interface lo2 {
        +       description draft-change
        +       admin-state enable
      hl: {"ethernet-1/9.0": warn}
    tables: {"r1 datastores: lo2": {set: [[candidate, "description draft-change", "+ ethernet-1/9.0"]]}}
    mark: {"r1 datastores: lo2": {candidate: info}}
  - caption: "commit now. ethernet-1/9.0 doesn't exist, so the whole commit fails, lo2 included. Running is still as it was."
    run:
      cmd: commit now
      out: |
        At line 6: Error in /network-instance[name=default]/interface[name=ethernet-1/9.0]:
            subinterface ethernet-1/9.0 not found
        Error: Commit failed
      hl: {"Error: Commit failed": bad}
    mark: {"r1 datastores: lo2": {candidate: bad, running: {"interface lo2": muted}}}
  - caption: "A fresh candidate with lo2's subinterface and the binding lo2.0. Every reference resolves, and all of it goes live at once."
    run:
      cmd: commit now
      out: "All changes have been committed. Leaving candidate mode."
      hl: {"All changes have been committed.": ok}
    tables: {"r1 datastores: lo2": {set: [[running, "description draft-change", "+ lo2.0"], [candidate, "(left)", "(left)"]]}}
    mark: {"r1 datastores: lo2": {running: ok, candidate: null}}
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

```quiz
question: "A new class-of-service definition must reach 20 routers, and later configuration refers to it. What does RFC 6241 Appendix E.2 recommend?"
choices:
  - text: "Lock, validate and checkpoint all 20, change them, and restore every changed router if any step fails"
    correct: true
    why: "A change that must land everywhere or nowhere uses the single-router steps in parallel on every router."
  - text: "Commit each router on its own and retry the failures later"
    why: "That suits a change like an NTP server, which may fail on some routers; here a partial change breaks later configuration."
  - text: "Nothing is needed, because a commit is all or nothing across the network"
    why: "A commit is atomic on one router only; full transactions across devices are called prohibitively expensive."
```

## gNMI: talking to the model over the network

A model needs a way in from outside. The **gRPC Network Management Interface (gNMI)** is one. It runs
over **gRPC**, a remote procedure call (RPC) framework: a program calls a function, and the function
runs on the router. gRPC carries the requests and answers over HyperText Transfer Protocol (HTTP)
version 2, encrypted with Transport Layer Security (TLS). gNMI has four operations:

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

Another protocol, the **Network Configuration Protocol (NETCONF)**, does the same job with the same
models over Secure Shell (SSH). The labs use gNMI.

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

<details class="deeper"><summary>Going deeper: where gRPC came from, and keeping a programmable router safe</summary>

**Where it came from.** gRPC was not built for networking. Google had long run its own services on
a single general-purpose RPC system called Stubby. In March 2015 Google decided to build the next
version of Stubby and make it open source, and that became gRPC (grpc.io, *About gRPC*). Its core
features include two-way streaming over an HTTP/2 transport. That streaming is exactly what
telemetry needs: one call that keeps sending for hours.

gNMI was then written by OpenConfig contributors on top of gRPC. Its specification describes it
as a gRPC-based protocol for changing and retrieving configuration on a device, and also for
streaming telemetry from the device to a collector, so that one service handles both jobs (gNMI
specification §1). In this module, the same gNMI port on r1 serves the Get and Set of `auto-gnmi`
and the subscriptions of `auto-telemetry`.

**Why safety matters more here.** A CLI is used by a few people who log in. A gNMI port can change
every setting on the router at machine speed. Anything that can do that must be guarded at least as
well as the console. Three layers do the guarding, and the labs show the first two.

1. **Encryption and identity of the router: TLS.** The gNMI session is encrypted, and in production
   the client checks the router's certificate against a certificate authority, so it knows it is
   talking to the real router (`auto-gnmi`, Concepts). In the lab, `gnmic --skip-verify` accepts
   the lab's self-signed certificate while keeping the session encrypted. That is a lab shortcut:
   skipping the check means the client would also accept an impostor.
2. **Who you are: authentication.** Every `gnmic` command in the labs carries a username and
   password (`-u` and `-p`), and the router checks them before answering. If each program has its
   own account, the router can tell programs apart, which the next layer depends on.
3. **What you may do: authorization.** RFC 3535's operators already asked for role-based access
   control and least privilege (§3). The IETF's answer for NETCONF and RESTCONF is the Network
   Configuration Access Control Model (RFC 8341). Users are put into groups, and ordered
   lists of rules say which groups may read, write or run which parts of the tree (§3.3.2). Its
   defaults are telling: when no rule matches, reading is permitted, writing is denied, and running
   operations is permitted (§5.1). A model can also mark a node as so sensitive that, by default,
   nobody but a special recovery session may write it (`default-deny-write`) or even read it
   (`default-deny-all`) (§3.5.2).

Least privilege fits automation well. A telemetry collector only ever needs to read. If its account
can only read, a stolen collector password can watch the network but not change it. A deploy
program needs to write, but perhaps only the parts of the tree it manages. Because every request
names a path, a rule can name a path too.

</details>

```show
title: The four gNMI operations
text: "ctrl's gnmic and r1, one command for each operation."
simplifies: "Each operation is one request and its reply; TCP, TLS and HTTP/2 are left out, and the replies are cut to one value."
scene:
  type: ladder
  parties: [{app: "program · gnmic"}, {r1: "r1 · SR Linux"}]
  from: "auto-gnmi (throwaway run), gnmic 0.49.0 against SR Linux r1"
simulate:
  - caption: "Capabilities asks what r1 supports: gNMI 0.10.0, 294 YANG models, JSON_IETF among the encodings."
    send:
      - {from: app, to: r1, label: "what do you support? (Capabilities)"}
      - {from: r1, to: app, label: "gNMI 0.10.0 · 294 models · JSON_IETF", at: 0.5}
  - caption: "Get reads the value at a path. It comes back as typed JSON, ready for the program to use."
    send:
      - from: app
        to: r1
        label: "Get …[name=ethernet-1/1]/admin-state"
        pdu: {proto: gNMI GetRequest, Path: "interface[name=ethernet-1/1]/admin-state", Type: CONFIG}
      - {from: r1, to: app, label: "admin-state: enable", at: 0.5}
  - caption: "Set changes configuration as one transaction. r1 answers with the operation and path it applied."
    send:
      - {from: app, to: r1, label: "change lo0's ipv4 (Set update)"}
      - {from: r1, to: app, label: "UPDATE interface[name=lo0]/…/ipv4", at: 0.5}
  - caption: "Subscribe asks once. In sample mode at 2 s, r1 then sends in-packets every 2 seconds without being asked again."
    send:
      - {from: app, to: r1, label: "stream in-packets, 2 s (Subscribe)"}
      - {from: r1, to: app, label: "in-packets 13 (…178.538)", at: 0.4}
      - {from: r1, to: app, label: "in-packets 13 (…180.539)", at: 0.8}
      - {from: r1, to: app, label: "in-packets 13 (…182.539)", at: 1.2}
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

<details class="deeper"><summary>Going deeper: when a Set is idempotent, and when it isn't</summary>

Ansible's glossary gives a careful definition: an operation is idempotent if doing it once gives
exactly the same result as doing it repeatedly without any intervening actions. Both halves
matter. "The same result" means the same router state, not the same reply message. "Without
intervening actions" means that if someone else changes the router between your two sends, all
bets are off, which is what drift detection is for.

Why does a program need this so badly? Because networks lose answers. A program sends a Set, and
the connection drops before the reply arrives. Did the change happen? The program can't know. If
sending again is safe, it simply sends again. If sending again could do something different the
second time, the program must first read the router, work out what happened, and decide. That is
slower, and it is exactly the kind of logic that has bugs.

**What the gNMI specification promises.** Each operation, read carefully, says what happens when
the target is already in some state:

- **Update** to a path that doesn't exist yet: the router must create it, as long as the path is
  valid in the schema (§3.4.4). Sent again, the values are already there, so nothing changes.
  Update is idempotent for the values it carries. But it can't remove anything: the specification
  says it is not possible to delete leaves with an update. So an update can't undo drift; an extra
  address someone added by hand stays.
- **Replace**: the values you send are set. Every leaf under the path that you *didn't* send is
  deleted, or, if the schema gives it a default, set back to that default (§3.4.4). That last
  detail is easy to miss. Replacing an interface without mentioning its `admin-state` doesn't
  leave admin-state as it was; it puts it back to the model's default. Replace is idempotent, and
  it also removes drift, which is why the configuration-as-code labs use it.
- **Delete** of a path that is already gone: the router must accept it silently (§3.4.6). So
  deleting twice is as safe as deleting once.

**NETCONF makes you choose.** NETCONF's `<edit-config>` shows the same design choice even more
plainly, because it offers both kinds (RFC 6241 §7.2):

| Operation | If the data already exists | If the data doesn't exist |
|---|---|---|
| `merge` (the default) | merged with what's there | created |
| `replace` | replaced | created |
| `create` | error, `data-exists` | created |
| `delete` | deleted | error, `data-missing` |
| `remove` | deleted | silently ignored |

`create` and `delete` are deliberately *not* idempotent: the second send fails. That is useful when
you want to be told ("I meant to add a new entry; if one is already there, something is wrong").
`merge`, `replace` and `remove` are the idempotent ones, the choice for a program that may resend.

**Where idempotence quietly breaks.** Even with the right operation, a few things can make the same
request give different results:

- **An entry without a key.** A list entry addressed by its key is the same entry every time, so
  sending it twice still leaves one entry. That is part of why YANG requires every configuration
  list to have a key (RFC 7950 §7.8.2).
- **A list whose order you set.** RFC 3535's operators asked that devices not arbitrarily reorder
  data such as ACLs (§3), because in such a list the order is part of the meaning. A program that
  adds "one more rule at the end" each time it runs grows the list on every run, so it is not
  idempotent. One that sends the whole ordered list with a replace is.
- **Something that isn't configuration.** An operation such as clearing a counter or restarting a
  process (SR Linux's `tools` tree) does something each time it is called. It has no "desired
  state" to converge on.

The labs test the property directly. In `auto-gnmi` Part 3 you send the exact same Set twice and
check that the router ends the same. `auto-iac-idempotence` shows the cost of getting it wrong from
the tool's side. A playbook with a task that reloads FRR every time reports `changed=1` on every
router on every run, even when nothing is different. Across a nightly run of 300 routers that is
300 "changes" a night, so nobody reads the report, and the one real change is lost in the noise.
Fixed, the quiet run reports `changed=0`, and `changed` becomes the list of things that were
actually wrong.

</details>

```show
title: Update merges, replace makes it exactly so
text: "lo0.0 on r1 holds two addresses, and a program sends a Set with one of them."
simplifies: "The address list read back with a Get after each Set; the Set replies are left out."
scene:
  type: table
  from: "auto-gnmi (throwaway run), gnmic 0.49.0 Set and Get against SR Linux r1"
tables:
  "r1 lo0.0":
    columns: [ip-prefix]
    rows: [["10.255.10.1/32"], ["10.255.99.1/32"]]
simulate:
  - caption: "Update with 10.255.10.1/32. It is already there and 10.255.99.1/32 is left alone, so the Get still shows both."
    mark: {"r1 lo0.0": {"10.255.99.1/32": warn}}
  - caption: "Replace with 10.255.10.1/32. That branch of the tree (the container) becomes exactly what was sent, so 10.255.99.1/32 is removed."
    tables: {"r1 lo0.0": {del: ["10.255.99.1/32"]}}
  - caption: "The same replace again, and the Get shows the same single address. That's idempotence: a program can resend its desired state whenever it's unsure."
    mark: {"r1 lo0.0": {"10.255.10.1/32": ok}}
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

```quiz
question: "A program's reply was lost, so it resends the same NETCONF edit-config. Which operation makes the resend fail?"
choices:
  - text: "create, which returns data-exists because the first send already made the entry"
    correct: true
    why: "create is deliberately not idempotent (RFC 6241 §7.2)."
  - text: "merge"
    why: "merge, the default, just merges the same values again."
  - text: "remove"
    why: "remove of data that is already gone is silently ignored."
```

## Telemetry: streaming instead of polling

The traditional way to watch a network is **polling**: every five minutes, ask each router for its
counters, often with the Simple Network Management Protocol (SNMP). Anything that happens between two
polls is invisible. A link that fails for twenty seconds and comes back looks fine at both polls; a
burst that fills a link for one minute is averaged into five.

Polling was a deliberate design choice, not an accident. SNMP's 1990 specification set out to
minimize the number and complexity of the functions in the agent on each device, which reduces the
development cost of agent software. Its strategy is that monitoring "at any significant level of
detail" is done mainly by the management station polling, with a few unsolicited messages, called
traps, guiding when and where to poll. The RFC says that limiting those unsolicited messages fits
its goals of simplicity and of keeping management traffic low
([RFC 1157 §3.1, §3.2.3](https://www.rfc-editor.org/rfc/rfc1157.html)). The cost of that simplicity
is the blind spot between two polls.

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

**SNMP's authors.** The May 1990 specification that chose polling was written by J. Case (SNMP
Research), M. Fedor and M. Schoffstall (Performance Systems International) and J. Davin (MIT
Laboratory for Computer Science) ([RFC 1157](https://www.rfc-editor.org/rfc/rfc1157.html)).

</details>

```show
title: Polling misses what streaming catches
text: "r1's ethernet-1/2 goes down for about 2 seconds between two polls."
simplifies: "The polls are 8 seconds apart in this run, not 5 minutes; times are r1's timestamps (UTC) to the millisecond."
scene:
  type: lanes
  from: "auto-telemetry (throwaway run), gnmic 0.49.0 against SR Linux r1"
  lanes: [{poll: poller (Get)}, {stream: on-change stream}]
  slots: [{a: "19:09:17.360"}, {b: "19:09:19.524"}, {c: "19:09:21.685"}, {d: "19:09:25.583"}]
simulate:
  - caption: "The poller asks, and the link is up. The collector has subscribed on change to oper-state."
    pins: {now: a}
    mark: {poll.a: {text: up, tone: ok}, stream.a: {text: "up (snapshot)", tone: ok}}
  - caption: "The link goes down. r1 pushes the change to the collector at once."
    pins: {now: b}
    mark: {stream.b: {text: down, tone: bad}}
  - caption: "2.16 seconds later it is back, and r1 pushes that too."
    pins: {now: c}
    mark: {stream.c: {text: up, tone: ok}}
  - caption: "The poller asks again and sees up. Both polls say up; the poller never knew."
    pins: {now: d}
    mark: {poll.d: {text: up, tone: ok}}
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

The idea of describing a system's configuration as a desired state, rather than as commands to type,
is older than router APIs, and one early root is on servers. CFEngine is one example: Mark
Burgess wrote its first version in 1993
([Interview with CFEngine founder and CTO Mark Burgess](https://www.usenix.org/blog/interview-cfengine-founder-and-cto-mark-burgess)). Later tools carried the idea on, and today the practice is called infrastructure as
code. What routers add is a model and a transaction underneath, so a desired state can be applied
all at once and checked against the router's own view.

<details class="deeper"><summary>Going deeper: the safety nets, in the standard and on SR Linux</summary>

Most of these ideas were on RFC 3535's list in 2002, years before "configuration as code" was a
phrase. The operators asked to dump and restore a configuration as a primitive operation. They
asked for text tools like `diff` and version control to work on configurations. And they asked that
distributing a configuration be separate from activating it, with devices able to hold more than
one configuration (§3). Each request became one of the safety nets in this Part.

**Diff needs a stable order.** A `diff` between yesterday's file and today's only helps if the
router prints the same configuration the same way each time. That is why the operators asked that
devices not reorder data arbitrarily (§3). A model helps here too. A program that compares values
by path doesn't care how lines are laid out, and `auto-config-as-code` compares only configuration
values, ignoring the state leaves that change all the time, so the diff shows real drift and not
counter noise.

**Distribute first, activate later.** A candidate is the "separate from activation" request made
real: the configuration is on the router, validated, and not yet in use. A commit activates it.

**Commit confirmed, two versions.** NETCONF standardized the timer in RFC 4741 (2006), and RFC 6241
revised it. A confirmed commit is reverted unless a confirming commit arrives within the timeout,
600 seconds by default; a client that wants to undo early, without waiting, sends `<cancel-commit>`
(§8.4.1). SR Linux has the same idea natively. Its documentation gives a default timer of 10
minutes, and two commands for ending it early: `tools system configuration confirmed-accept` keeps
the change, and `tools system configuration confirmed-reject` reverts it at once (Nokia,
*Configuration management*).

Notice the shape of each command: `tools` is the tree of operations rather than data,
`system configuration` is the area, and the last word is the action. In the lab you set a short
timer on purpose (`commit confirmed timeout 10`, in seconds) so you can watch the rollback happen.

Why have a timer at all, if you could just undo by hand? Because the change that most needs undoing
is the one that cuts you off: a bad filter or a shut-down interface on the management path. Then
there is no "by hand". The timer is the router deciding for itself, which is the only party still
able to.

**Checkpoints keep more than one past.** A confirmed commit's rollback only reaches the
configuration just before it. A **checkpoint** is a saved copy of the whole running configuration
that you can return to later, the "devices should hold multiple configurations" request. On SR Linux
they are files in `/etc/opt/srlinux/checkpoint`, named `checkpoint-<number>.json`, where the lowest
number is the most recent. By default the 10 most recent are kept, and a setting, `max-checkpoints`,
changes that. They are not made on every commit unless you configure that (Nokia, *Configuration
management*).

To go back, `tools system configuration checkpoint 0 revert` is run from a candidate session:
`checkpoint 0` picks the most recent saved checkpoint, and `revert` loads it, discards any changes
in your candidate, and commits it. So even going back is one ordinary, all-or-nothing commit. The
lab also saves checkpoints by name, such as `golden`, which is easier to read than a number that
shifts as new checkpoints arrive.

The two nets cover different times. Commit confirmed covers the first minutes after a change, when
you might be locked out. A checkpoint covers the hours or days after, when a change that passed
every check turns out to cause trouble under real load (`auto-config-as-code`, Concepts).

</details>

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

## Summary

- Scripts that type commands and read screens break, because the text is laid out for people, a
  change typed line by line can stop halfway, and the script must keep asking to notice anything
  new.
- A data model describes everything the router knows as a tree of typed values. Each value has a
  path that means the same thing however the command line prints it.
- Configuration is what you asked for and state is what is true now. A check that a change worked
  reads state.
- Edits go into a candidate, and a commit checks the whole draft before applying all of it or none
  of it.
- gNMI gives programs four operations on the model: Capabilities, Get, Set and Subscribe. NETCONF
  does the same job over SSH.
- An update merges with what is there, and a replace makes a path exactly what was sent. Sending the
  same Set again leaves the router in the same state, so a program can safely retry.
- Polling misses whatever happens between two polls. With streaming telemetry the router pushes
  values, on a timer for counters and on change for states.
- Configuration as code keeps the desired state in reviewed files, compares it with the router to
  find drift, and uses commit confirmed, rollback and checks to recover from a bad change.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Data model | The agreed shape of a router's configuration and live state as structured data; written in YANG | A data model: the router as a tree of named values |
| Path | The route from the top of the tree to one value, with list entries picked by key | A data model: the router as a tree of named values |
| Configuration | What you asked for | Configuration and state |
| State | What is actually true right now; it can be read but never set | Configuration and state |
| Datastore | One of the copies of the tree a router holds: running, candidate or state | Datastores and transactions |
| Commit | Checks the whole candidate, then applies all of it at once | Datastores and transactions |
| Transaction | A change that happens completely or not at all | Datastores and transactions |
| gNMI | A protocol over gRPC for reading, changing and streaming the values in a model | gNMI: talking to the model over the network |
| Idempotence | Applying the same change once or ten times leaves the router in the same state | Set: update, replace and the same result twice |
| Streaming telemetry | The collector subscribes once and the router pushes values as they arrive | Telemetry: streaming instead of polling |
| Drift | The difference between the desired configuration and what is running | Configuration as code |
| Commit confirmed | A change the router undoes by itself unless you confirm it in time | Configuration as code |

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
- `auto-troubleshooting`: three tickets on a team's gNMI automation: a drift report, a retired address that
  still answers, and a link that is down although the deploy's validation passes.
- `auto-iac-idempotence` and `auto-iac-tofu-state`, in `auto-iac-intro`: idempotence and drift again,
  with Ansible and OpenTofu instead of gNMI.
- `auto-observability-promql`, in `auto-monitoring`: turning byte counters into rates, and why a counter
  reset needs care.

Three reading lessons go deeper before the labs that use them: `auto-reading-yang-datastores`,
`auto-reading-gnmi-telemetry` and `auto-reading-config-as-code`.

## Reference

- J. Schoenwaelder, ["RFC 3535: Overview of the 2002 IAB Network Management Workshop"](https://www.rfc-editor.org/rfc/rfc3535.html), 2003: the June 2002 workshop in Reston, SNMP good for monitoring but not widely used for configuration, complete configurations not retrievable, the CLI as a troublesome programmatic interface, operator requirements, the XML recommendation (§2.1, §2.4, §3, §4, §5, §6; why typing breaks).
- ["RFC 6244: An Architecture for Network Management Using NETCONF and YANG"](https://www.rfc-editor.org/rfc/rfc6244.html), 2011: the NETCONF working group formed from the workshop's directions (§1, why typing breaks).
- ["RFC 4741: NETCONF Configuration Protocol"](https://www.rfc-editor.org/rfc/rfc4741.html), December 2006: XML encoding, configuration data distinguished from state data (§1.3); ["RFC 6020: YANG"](https://www.rfc-editor.org/rfc/rfc6020.html), October 2010 (why typing breaks).
- [IETF Datatracker, NETCONF working group history](https://datatracker.ietf.org/wg/netconf/history/): group started April 2003; [IETF Datatracker, netmod working group history](https://datatracker.ietf.org/wg/netmod/history/): group started April 2008 (Introduction).
- R. Enns (Juniper Networks), editor, RFC 4741, December 2006, front matter; M. Bjorklund (Tail-f Systems), editor, [RFC 6020](https://www.rfc-editor.org/rfc/rfc6020.html), October 2010: §16 Contributors (Bierman, Lengyel, Partain, Schoenwaelder, Shafer) and §6 (C-like syntax chosen for readability, similar to SMIng) (Introduction; why YANG looks like C).
- F. Strauss and J. Schoenwaelder, ["RFC 3780: SMIng - Next Generation Structure of Management Information"](https://www.rfc-editor.org/rfc/rfc3780.html), Experimental, May 2004 (why YANG looks like C).
- J. Case, M. Fedor, M. Schoffstall, J. Davin, ["RFC 1157: A Simple Network Management Protocol (SNMP)"](https://www.rfc-editor.org/rfc/rfc1157.html), May 1990: §3.1 (minimize agent functions), §3.2.3 (monitoring mainly by polling, traps guide it, few unsolicited messages for simplicity and low traffic) (telemetry: why polling; Going deeper: subscription modes and why SNMP counters wrap).
- [Learn SR Linux: SR Linux and YANG](https://learn.srlinux.dev/yang/) (Nokia's SR Linux learning site): SR Linux designed ground-up with YANG data modeling in a central role (Introduction).
- C. Lebsack and R. Shakir, ["SNMP is dead"](https://research.google/pubs/pub47773/), NANOG 73, 2018: streaming telemetry deployed in production at Google to monitor devices from multiple vendors (Introduction).
- [Interview with CFEngine founder and CTO Mark Burgess](https://www.usenix.org/blog/interview-cfengine-founder-and-cto-mark-burgess): Burgess wrote the first version of CFEngine in 1993 (Configuration as code).
- [RFC 7950: The YANG 1.1 Data Modeling Language](https://www.rfc-editor.org/rfc/rfc7950.html), §7 (statements: `container`, `list`, `leaf`, `leaf-list`, `must`, `when`, `augment`, `deviation`), §9 (built-in types, `leafref`): Going deeper on YANG modules.
- [RFC 8343 §5](https://www.rfc-editor.org/rfc/rfc8343.html#section-5): the IETF interfaces YANG module.
- [RFC 8342 §5.1.1–§5.1.4, §5.3](https://www.rfc-editor.org/rfc/rfc8342.html#section-5): NMDA datastores `<startup>`, `<candidate>`, `<running>`, `<intended>` (read-only) and `<operational>`; §5.3.2 for configuration that is intended but not operational.
- [Nokia SR Linux 25.10 Configuration Basics: Configuration management](https://documentation.nokia.com/srlinux/25-10/books/config-basics/configuration-management.html): shared (CLI default), private and exclusive candidates; startup file `/etc/opt/srlinux/config.json` and `save startup`.
- [SR Linux data center fabric blueprint: Fabric management (community guide, not Nokia documentation)](https://jerrodgerth.github.io/dc-blueprint/mgmt/mgmt-cli): commit validation by the YANG model, then by the applications.
- [OpenConfig gNMI Specification](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md): §2.1 and §2.2.1 (timestamp: nanoseconds since the Unix epoch, time the data was collected), §2.2.2 (`PathElem`), §2.3 (encodings), §2.7 (origin), §3.4 and §3.4.3 (Set order delete → replace → update, all or nothing), §3.5.1.2–§3.5.1.5 (Subscribe modes, `sample_interval`, `suppress_redundant`, `heartbeat_interval`), §3.5.1.4 and §3.5.2.3 (`sync_response`).
- [gNMI path conventions: Wildcards in paths](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-path-conventions.md): `*` (one level) and `...` (any number of levels).
- [gRPC over HTTP2 protocol](https://github.com/grpc/grpc/blob/master/doc/PROTOCOL-HTTP2.md): length-prefixed message (1-byte compressed flag, 4-byte length).
- [IANA Service Name and Transport Protocol Port Number Registry](https://www.iana.org/assignments/service-names-port-numbers): TCP 9339 `gnmi-gnoi`.
- [RFC 7951 §4, §6.1](https://www.rfc-editor.org/rfc/rfc7951.html): module-qualified member names; 64-bit numbers as strings.
- [RFC 6241 §7.2, §8.4](https://www.rfc-editor.org/rfc/rfc6241.html): NETCONF `<edit-config>` operations; confirmed commit, default timeout 600 seconds. [RFC 6242](https://www.rfc-editor.org/rfc/rfc6242.html): NETCONF over SSH, port 830. [RFC 8040](https://www.rfc-editor.org/rfc/rfc8040.html): RESTCONF.
- [RFC 2863](https://www.rfc-editor.org/rfc/rfc2863.html): `ifInOctets` (Counter32) and `ifHCInOctets` (Counter64).
- RFC 3535 again, for Going deeper on SNMP and configuration: writable MIB objects lacking and too little deployed, slow bulk retrieval, no easy retrieval and playback (§2.1); replaying saved text commands (§2.4); complete configurations not retrievable, MIB modules late, credentials complex, instrumentation hard, a disincentive to match every CLI command (§4); SNMP not eliminated (§5); stop forcing writable MIB modules, focus on configuration, XML yes, HTML or HTTP no (§6). Its §3 list (configuration apart from state, dump and restore, `diff` and no arbitrary reordering, role-based access and least privilege, distribution apart from activation, transactions across devices) is used in the folds on idempotence, safety nets and access control.
- R. Shakir, A. Shaikh, M. Hines, ["draft-openconfig-netmod-opstate-01"](https://datatracker.ietf.org/doc/html/draft-openconfig-netmod-opstate-01), July 2015 (Informational Internet-Draft, expired): intended configuration, applied configuration and derived state; parallel `config` and `state` containers; every configuration leaf with a matching state leaf (Going deeper: intended, applied and derived).
- [RFC 8342 §3, §5.1.4, §5.3](https://www.rfc-editor.org/rfc/rfc8342.html): definition of applied configuration; checking whether `<intended>` appears in `<operational>`; `<operational>` holding all `config true` and `config false` nodes in use (Going deeper: intended, applied and derived).
- [RFC 6241 §7.2, §8.3.1, §8.4.1, Appendix E.2](https://www.rfc-editor.org/rfc/rfc6241.html): `merge`, `replace`, `create` (`data-exists`), `delete` (`data-missing`) and `remove` (silently ignored); a candidate shared among sessions; confirmed commit reverted when the session ends unless `<persist>`, `<persist-id>`, `<cancel-commit>`; the two classes of multi-device change and the parallel lock, validate, checkpoint, change and restore steps, full transactions across devices prohibitively expensive (Going deeper folds on transactions, idempotence and safety nets).
- [Nokia SR Linux 25.10 Configuration Basics: Configuration management](https://documentation.nokia.com/srlinux/25-10/books/config-basics/configuration-management.html), again: shared candidate commits every user's changes; commit confirmed default 10 minutes, `tools system configuration confirmed-accept` and `confirmed-reject`; checkpoints in `/etc/opt/srlinux/checkpoint` as `checkpoint-<number>.json`, lowest number most recent, 10 kept by default (`max-checkpoints`), not automatic unless configured, `checkpoint 0 revert` from a candidate (Going deeper: the safety nets).
- [OpenConfig gNMI Specification §1, §3.4.4, §3.4.6](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md): one gRPC service for configuration and telemetry; update creates a missing path and can't delete leaves; replace deletes unsent leaves or resets them to their schema default; deleting a missing path silently accepted (Going deeper: when a Set is idempotent).
- [Ansible glossary: Idempotency](https://docs.ansible.com/ansible/latest/reference_appendices/glossary.html): the same result once or repeatedly, without intervening actions (Going deeper: when a Set is idempotent).
- [About gRPC](https://grpc.io/about/): Google's Stubby, the March 2015 decision to build its next version as open source, bi-directional streaming over HTTP/2 (Going deeper: where gRPC came from).
- [RFC 8341](https://www.rfc-editor.org/rfc/rfc8341.html): Network Configuration Access Control Model for NETCONF and RESTCONF: groups and ordered rule-lists (§3.3.2), defaults read permit, write deny, exec permit (§5.1), recovery session (§1.1), `default-deny-write` and `default-deny-all` (§3.5.2) (Going deeper: keeping a programmable router safe).
- [RFC 7950 §7.8.2](https://www.rfc-editor.org/rfc/rfc7950.html#section-7.8.2): a key is required on every configuration list (Going deeper: when a Set is idempotent).
- Repository material: `auto-yang` implementation notes (SR Linux CLI generated from its native models; FRR `mgmtd`, converted daemons in FRR 10.4, no gNMI server, `commit confirmed` or named checkpoints; veth behavior of `admin-state disable`); `auto-gnmi` Concepts and Part 3 (TLS, `--skip-verify`, the repeated Set); `auto-config-as-code` Concepts (named checkpoints, `commit confirmed timeout 10`, CONFIG-only diffs); `auto-iac-idempotence` (`changed=1` from a reload task, `changed=0` on a quiet run).
