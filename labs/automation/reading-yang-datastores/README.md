# YANG data models and NMDA datastores

## Introduction

**What this lesson is about.** A router knows thousands of facts: interface names, Internet Protocol (IP) addresses, routing tables, neighbor states, and packet counters. This lesson covers three things:

- how a modern router organizes all of that into one typed tree, written in a language called Yet Another Next Generation (YANG);
- how it checks a change before the change touches live traffic;
- how the Network Management Datastore Architecture (NMDA) keeps drafts, the configuration in use, and live state apart.

**Where the module's story stands.** `auto-primer` told how operators' 2002 complaint about
screen-scraping led to model-driven standards, and sketched the ideas this module teaches. This lesson
takes the first two of them, the data model and the datastores, and goes into depth before the
`auto-yang` lab shows them live on a router.

**Where YANG came from.** YANG, the language for writing data models, was built for the Network Configuration Protocol (NETCONF) and first published as Request for Comments (RFC) 6020. Its syntax is similar to SMIng, an earlier modeling language, and to C and C++. RFC 6020 says that C-like syntax "was chosen specifically for its readability", because YANG values the time and effort of the people who read models above those of the people who write them and build its tools ([RFC 6020 §6](https://www.rfc-editor.org/rfc/rfc6020.html#section-6)). The trade-off is plain: a model reads easily to an engineer, while every program that uses it needs a YANG parser.

YANG 1.1, RFC 7950, is the version this lesson uses. Both documents came from the Internet Engineering Task Force (IETF); their dates and authors follow.

**YANG's versions.** NETCONF dates from 2006. YANG for it was published as RFC 6020 in October 2010,
edited by Martin Bjorklund of Tail-f Systems. SMIng, the earlier modeling language its syntax
resembles, was published as an Experimental RFC in 2004. YANG 1.1, RFC 7950, followed in August
2016. Its abstract calls it a maintenance release that addresses ambiguities and defects in the
original specification, with a small number of backward incompatibilities from version 1
([RFC 7950](https://www.rfc-editor.org/rfc/rfc7950.html)). Both documents came from the IETF's
NETCONF Data Modeling Language working group, which started in April 2008
([IETF Datatracker, netmod history](https://datatracker.ietf.org/wg/netmod/history/)).

**The datastore architecture.** RFC 8342 was written by five people from vendors and a university:
Martin Bjorklund (Tail-f Systems), Juergen Schoenwaelder (Jacobs University), Phil Shafer and Kent
Watsen (Juniper Networks) and Robert Wilton (Cisco Systems). Its decision, and the problem it solved, are the subject of the NMDA Part below.

**Where this lesson fits.** It is the second lesson of the module *Model-driven operations and
telemetry*, after `auto-primer`. `auto-yang` is its lab; `auto-reading-gnmi-telemetry` comes next,
and takes the same tree onto the network with the gRPC Network Management Interface (gNMI).

## Before you start

This lesson builds on the module's opening lesson, *Network automation basics*. It assumes the ideas
taught there: a data model as a tree of named values, the path to a value, configuration versus
state, and staging a change in a candidate before a commit applies it. You should also be able to
read an address with its prefix length, such as a /31, and know that a routing protocol runs
sessions with neighbors. The examples use Nokia SR Linux.

## The problem: text for humans versus data for programs

Imagine managing a warehouse by calling someone on the phone, asking them to read a clipboard aloud, and transcribing their voice into a spreadsheet. It works until they change the order they read the columns, abbreviate a label, or mishear a number.

That is what Command-Line Interface (CLI) screen-scraping does: a program reads text that was printed for people. Every router vendor prints slightly different tables. Long interface names wrap across two lines, and column headings change between software releases.

Changes have the same problem. A traditional router applies typed configuration lines one by one. Type twenty lines, and if line fourteen fails because of a typo, lines one to thirteen are already live. The router is left half-configured, in a state nobody intended.

Model-driven networking flips the design. The old way wrote a CLI first and bolted an Application Programming Interface (API) on later. The new way defines the router's whole configuration and state first, as a formal **data model**. The model is a contract a program can read: it names every setting and every counter, gives each one an exact data type, and states the rules that connect them. People (through the CLI) and programs (through network APIs) then work on that same tree.


```show
title: "Reading and changing a router, two ways"
text: "The warehouse phone call against a shared form: screen-scraping and typed lines, then a data model."
simplifies: "Three properties from this section; the YANG tree comes next."
scene:
  type: lanes
  lanes: [{cli: CLI text}, {model: a data model}]
  slots: [{read: reading}, {change: a 20-line change}, {bad: line 14 fails}]
simulate:
  - caption: "A script reads a table printed for people; the next software release moves a column. With a model, it reads a value at a path."
    pins: {now: read}
    mark: {cli.read: {text: parse a printout, tone: warn}, model.read: {text: a value at a path, tone: ok}}
  - caption: "Typed lines apply one by one. A model-driven change is one transaction against the whole configuration."
    pins: {now: change}
    mark: {cli.change: {text: one line at a time, tone: warn}, model.change: {text: one transaction, tone: ok}}
  - caption: "Line 14 has a typo: lines 1 to 13 are already live, and the router is half configured. The transaction is checked first and rejected whole."
    pins: {now: bad}
    mark: {cli.bad: {text: half configured, tone: bad}, model.bad: {text: nothing applied, tone: ok}}
```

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

YANG 1.1 is the language network operating systems use to describe that tree. Request for Comments (RFC) 7950 defines it. A model is written in **modules**, such as `srl_nokia-interfaces` or `openconfig-interfaces`. Each module owns a **namespace**: a unique name, so two modules that both define a branch called `interface` never collide.

A YANG tree is built from four kinds of node, plus a flag on each node:

- **Container** (RFC 7950 §7.5): a folder that groups related nodes. It holds no value of its own. For example, `ipv4` groups an interface's IP version 4 (IPv4) settings, and `statistics` groups its packet counters.
- **List** (RFC 7950 §7.8): a table of entries that all have the same shape, such as `interface` or `address`. Every list that holds configuration needs a **key** (RFC 7950 §7.8.2). The key is one or more leaves whose values name each entry uniquely, such as `name` (`ethernet-1/1`) or `ip-prefix` (`10.0.1.0/31`).
- **Leaf** (RFC 7950 §7.6): one named value at the tip of a branch. It has a strict type: an integer in a range, a string, a boolean, an IP prefix, or an enumeration such as `enable` or `disable`.
- **Leaf-list** (RFC 7950 §7.7): several simple values of one type, in order or not, with nothing below them. An example is a list of enabled services (`[ gnmi ]`).
- **The config flag** (RFC 7950 §7.21.1): every node is either `config true` (configuration you can write) or `config false` (state the router fills in itself). Under a `config false` container, every child is read-only too.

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

The path names the key at every list level. So two programs that ask for `/interface[name=ethernet-1/1]/description` always mean the same leaf, however the CLI chooses to lay out its display.

<details class="deeper"><summary>Going deeper: how the tree is written as JavaScript Object Notation (JSON, RFC 7951)</summary>

A program never sees the tree as a drawing; it sees it encoded. The common encoding is JSON as
defined by RFC 7951, which the gRPC Network Management Interface (gNMI) calls `JSON_IETF`. That RFC
exists because YANG 1.1 itself defines only an Extensible Markup Language (XML) encoding, while
newer protocols such as RESTCONF wanted to carry the same modeled data as JSON
([RFC 7951 §1](https://www.rfc-editor.org/rfc/rfc7951.html#section-1)). Ladislav Lhotka wrote RFC 7951, and it was published in August 2016, the same
month as YANG 1.1. Its rules, each with the
problem it solves:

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

<details class="deeper"><summary>Going deeper: one leaf, three ways to write its path</summary>

The path in the worked example is the friendly form most tools print. But the same leaf is written
in at least three slightly different ways, depending on who is asking. They all carry the same
information: the node names from the root down, and the key values at every list. What changes is
the punctuation. Knowing all three saves a lot of confusion when you copy a path from one tool into
another.

**1. The YANG form, inside the model itself.** When a module needs to point at a node, in a `must`
or `when` expression or in a leaf of type `instance-identifier` (RFC 7950 §9.13), it uses XPath
syntax with module prefixes. RFC 7950 §9.13 says every node name in an `instance-identifier` "MUST
be qualified with explicit namespace prefixes", and the square-bracket predicates are used only to
give the values of list keys. On the lesson's example module from the next section, the MTU of one
port reads:

```text
/ex:port[ex:name='eth1']/ex:mtu
```

Every step carries the prefix `ex:`, and the key value is a quoted string. A list with two keys gets
two predicates in a row; the RFC's own example is `/ex:system/ex:server[ex:ip='192.0.2.1'][ex:port='80']`
(§9.13.4). This form is precise but noisy, which is why people rarely type it by hand.

**2. The gNMI form, on the wire.** The gRPC Network Management Interface (gNMI) does not send a path
as text at all. Its path conventions describe a path as an ordered list of elements. Each element
has a `name` and an optional `key` map, and the keys are strings "regardless of their type within
the schema". So `subinterface[index=0]` travels with the key `index` set to the string `"0"`, even
though the model types `index` as a number. The text form with `/` and `[key=value]` is how tools
such as `gnmic` print the list of elements.

The conventions also allow two kinds of wildcard: `*` in place of a name or a key value, and an
element with its keys left out, which matches every entry of that list. That is how one request asks
for "every interface" without naming them. A gNMI path can also carry an **origin**, which says
which family of models it belongs to; SR Linux lets a client put the origin in the path prefix or in
the paths, but not both at once.

**3. The RESTCONF form, in a web address.** RESTCONF (RFC 8040) is the IETF's way to reach the
same YANG tree over the Hypertext Transfer Protocol (HTTP). The path becomes part of the Uniform
Resource Locator (URL), so it has to follow URL rules (RFC 8040 §3.5.3):

- the first node, and any node whose module differs from its parent's, carries its **module name**
  and a colon, such as `srl_nokia-interfaces:interface`;
- a list entry is written `list=key`, with several keys separated by commas in the order of the
  YANG `key` statement;
- characters that mean something in a URL are **percent-encoded**. A `/` inside a key value becomes
  `%2F`, which matters a lot on routers whose interface names contain slashes.

The worked example's path, spelled the RESTCONF way under the `/restconf` root that RFC 8040's
examples use, is:

```text
/restconf/data/srl_nokia-interfaces:interface=ethernet-1%2F1/subinterface=0/ipv4/address=10.0.1.0%2F31
```

The `data` resource stands for the combined configuration and state that the client can reach (RFC
8040 §3.3). The slashes inside `ethernet-1/1` and `10.0.1.0/31` would otherwise split the
path in the wrong places, so they are encoded.

| Form | Where you meet it | Module names | Key syntax |
|---|---|---|---|
| YANG XPath / `instance-identifier` | inside models: `must`, `when`, leaf values | a prefix on every node | `[ex:name='eth1']` |
| gNMI path | gNMI requests, `gnmic` output | an optional origin | a key map; text form `[name=ethernet-1/1]` |
| RESTCONF URL | HTTP requests | module name where it changes | `=value`, with `/` as `%2F` |

The SR Linux command line is a fourth, human view of the same tree: `interface ethernet-1/1
subinterface 0`, with spaces instead of slashes. Under all four sits one schema, so a path that is
valid in one form names exactly one node in the others.

</details>

```show
title: Walking a path down the tree
text: The worked example's path, one segment at a time, on r1 of a throwaway auto-yang run.
simplifies: Only the branch the path follows, and the leaves r1 returned for it; the rest of the interface tree is left out.
scene:
  type: tree
  from: "throwaway run of auto-yang, SR Linux v25.10.1: info flat from running / state on r1"
  nodes:
    - {id: intf, label: interface ethernet-1/1}
    - {id: ia, parent: intf, label: admin-state enable}
    - {id: sub, parent: intf, label: subinterface 0}
    - {id: ipv4, parent: sub, label: ipv4}
    - {id: ipa, parent: ipv4, label: admin-state enable}
    - {id: addr, parent: ipv4, label: address 10.0.1.0/31}
    - {id: origin, parent: addr, label: origin static, hidden: true}
    - {id: status, parent: addr, label: status preferred, hidden: true}
simulate:
  - caption: "interface is a list; the key name=ethernet-1/1 picks one entry."
    mark: {intf: {text: "list: pick by name", tone: info}}
  - caption: "subinterface is another list; index=0 picks logical subinterface 0."
    mark: {sub: {text: "list: pick by index", tone: info}}
  - caption: "ipv4 is a container, a folder with no key and no value of its own."
    mark: {ipv4: {text: "folder (container)", tone: muted}}
  - caption: "address is a list keyed by ip-prefix. The full path names one exact entry, the same on every router using this model."
    mark: {addr: {text: "list: pick by prefix", tone: ok}}
  - caption: "Read from state, the entry carries leaves the router filled in: where the address came from, and that it is preferred."
    add: [origin, status]
    mark: {origin: {text: "read-only (config false)", tone: muted}, status: {text: "read-only (config false)", tone: muted}}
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

<details class="deeper"><summary>Going deeper: list rules that bite: keys, unique and ordered-by</summary>

Lists are where most real configuration lives: interfaces, addresses, neighbors, filter rules. Three
rules about lists explain a lot of the error messages and surprises you meet in practice.

**Key leaves are special.** RFC 7950 §7.8.2 says "All key leafs MUST be given values when a list
entry is created." It also says any `default` on a key leaf, or on its type, is ignored, and so is
any `mandatory` statement. That makes sense once you remember what a key is for: it is the entry's
name. An entry can't have a "default name", because then two entries could end up with the same one.
So you can never create an `address` entry without saying its `ip-prefix`, and a path to it always
names the prefix.

A key also means a different key value is a different entry. `address[ip-prefix=10.0.1.0/31]` and
`address[ip-prefix=10.0.1.2/31]` are two separate rows, not one row edited. If you want to "change"
a key, you delete one entry and create the other, and in a transaction both happen together.

**State lists may have no key at all.** The same section says the key "MUST be present if the list
represents configuration and MAY be present otherwise." A read-only list, such as a log of recent
events, can be keyless. RESTCONF (RFC 8040 §3.5.3) points out the cost: one entry of such a list may
not be addressable on its own, so a client reads the whole list and picks through it. Inside YANG's
own path syntax, the only handle left is position: RFC 7950 §9.13.4 shows `/ex:stats/ex:port[3]`
for the third entry of a list without keys, and a position changes as soon as entries come and go.

**`unique` adds a second rule of uniqueness.** The key already makes each entry's name unique.
Sometimes other leaves must be unique too. RFC 7950 §7.8.3 lets a model say that the combined values
of some leaves "MUST be unique within all list entry instances in which all referenced leafs exist
or have default values". The RFC's own example is a list of servers where no two entries may share
both the same IP address and the same port. Notice the condition at the end: an entry that lacks one
of those leaves, with no default to fill it, is left out of the check.

**`ordered-by` says whether the order is yours or the router's.** Most lists don't care about order.
Interfaces are interfaces, whichever comes first. RFC 7950 §7.7.7 calls this `ordered-by system`,
and it is the default: the router may store and return the entries in any order it likes, usually
sorted by key. Some lists do care, though. In a list of filter rules or policy statements, where an
earlier match can decide the result, the order is part of the meaning. For those, a model says
`ordered-by user`: "The entries in the list are ordered according to an order defined by the user,"
and the server keeps that order. The statement is ignored for state data, because nobody writes it.

This rule has history behind it. At a 2002 workshop held by the Internet Architecture Board,
written up as RFC 3535, operators asked that ordinary text tools such as `diff` and version control
work on configurations, and that devices therefore not reorder data such as access control lists
(RFC 3535 §3, requirement 10). `ordered-by user` is the schema's way of keeping that promise.

For automation, the practical rules are short:

- **Before diffing a system-ordered list, sort it by key.** The order the router returned is not
  meaningful, so two equal configurations may print in different orders. `auto-reading-config-as-code`
  uses this rule when it canonicalizes configurations.
- **Never sort a user-ordered list.** Its order is configuration. Moving one entry is a real change,
  and a diff should show it.
- **Expect a key-less state list to come back whole.** Filter it in your program, not in the path.

</details>

```quiz
question: "A list of filter rules is ordered-by user. Before diffing two copies, should your script sort its entries by key?"
choices:
  - text: "No; in a user-ordered list the order is configuration, so moving an entry is a real change"
    correct: true
    why: "RFC 7950 §7.7.7: the server keeps the order the user defined. Sorting would hide a change."
  - text: "Yes; the router may return entries in any order"
    why: "That is true of ordered-by system lists, the default, not of user-ordered ones."
  - text: "Yes; ordered-by only matters for state data"
    why: "It is the other way round: ordered-by is ignored for state data."
```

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

A YANG schema does more than name fields. It works like a compiler for router configuration: it refuses a broken change before the change reaches the forwarding plane. RFC 7950 defines four kinds of check:

- **Type and range checks** (RFC 7950 §9): an enumeration leaf like `admin-state` accepts only `enable` or `disable`. A Maximum Transmission Unit (MTU) leaf accepts only integers inside its declared range. An IP prefix leaf must match a valid Classless Inter-Domain Routing (CIDR) pattern.
- **`leafref`** (RFC 7950 §9.9): a pointer. The leaf's value must match an entry that exists elsewhere in the tree. For example, attaching `ethernet-1/2.0` to `network-instance default` uses a `leafref` into `/interface/subinterface`. If `ethernet-1/2` or its `subinterface 0` doesn't exist in the candidate, validation fails.
- **`must`** (RFC 7950 §7.5.3): a rule across several fields, written as a true-or-false expression. The expression language is the XML Path Language (XPath), borrowed from the Extensible Markup Language (XML). It can stop two subinterfaces from claiming overlapping subnets, or forbid an unsupported combination of features.
- **`when`** (RFC 7950 §7.21.5): a branch is valid only while another leaf has a given value. For instance, Virtual LAN (VLAN) tagging leaves only apply when `vlan-tagging` is `true`.

Think of a database schema with foreign keys. Every reference must point to something real and every number must be in bounds, or nothing is written.

What YANG validation **cannot** catch is a bad intention. Setting `admin-state: disable` on your own management interface is valid YANG. So is advertising the wrong Border Gateway Protocol (BGP) prefix. Schema checks stop broken syntax and dangling references; only checking the live network tells you whether it still works.

<details class="deeper"><summary>Going deeper: XPath in must and when, and what the validator really walks</summary>

`must` and `when` hold expressions in XPath 1.0, evaluated against the candidate tree with the node
being checked as the starting point. YANG did not invent that language: RFC 7950 says it relies on
XPath 1.0 as a notation for references between nodes
([RFC 7950 §6.4](https://www.rfc-editor.org/rfc/rfc7950.html#section-6.4)). XPath 1.0 is a World
Wide Web Consortium (W3C) language for addressing parts of an XML document
([W3C, XPath 1.0](https://www.w3.org/TR/1999/REC-xpath-19991116/)). It is a W3C Recommendation of 16 November 1999, edited by James Clark and Steve
DeRose. Reusing it means YANG inherits
XPath's own rules too: numbers in XPath 1.0 are double-precision floating-point values, so RFC 7950
warns that some 64-bit integer and decimal values can't be represented exactly in an expression
(§6.4). `..` is the parent, `current()` is the node itself, and `deref()` follows a leafref to the
node it points at. A simplified example:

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
simplifies: Only the branches the reference joins. The commands ran as one block after enter candidate, so At line 3 counts its lines.
scene:
  - type: tree
    from: "throwaway run of auto-yang, SR Linux v25.10.1, r1's running configuration"
    nodes:
      - {id: ni, label: network-instance default}
      - {id: nie11, parent: ni, label: interface ethernet-1/1.0}
      - {id: nisys, parent: ni, label: interface system0.0}
      - {id: nie12, parent: ni, label: interface ethernet-1/2.0, hidden: true}
      - {id: if, label: interface}
      - {id: e11, parent: if, label: ethernet-1/1}
      - {id: e11s, parent: e11, label: subinterface 0}
      - {id: e12, parent: if, label: ethernet-1/2}
      - {id: e12a, parent: e12, label: admin-state disable}
  - {type: terminal, host: "r1 (SR Linux)", prompt: "#", from: "throwaway run of auto-yang, SR Linux v25.10.1"}
simulate:
  - caption: "Each interface in network-instance default is a pointer (a leafref) into /interface/subinterface: it must name a subinterface that exists. ethernet-1/1.0 does."
    mark: {nie11: {text: "→ ethernet-1/1 sub 0", tone: ok}, e11s: ok}
  - caption: "The candidate adds ethernet-1/2.0. ethernet-1/2 exists, but it has no subinterface 0."
    add: [nie12]
    mark: {nie12: {text: "→ no target", tone: bad}, e12: {text: no subinterface, tone: warn}}
    run: {cmd: set / network-instance default interface ethernet-1/2.0, out: ""}
  - caption: "commit now validates the whole candidate first. The leafref has no target, so the commit fails and names the path. Running is unchanged."
    run:
      cmd: commit now
      out: |
        At line 3: Error in /network-instance[name=default]/interface[name=ethernet-1/2.0]:
            subinterface ethernet-1/2.0 not found
        Error: Commit failed
      hl: {"subinterface ethernet-1/2.0 not found": bad, "Commit failed": bad}
  - caption: "Disabling your own management interface would pass every check. Valid YANG isn't the same as a working network."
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

Early management protocols mixed up what an operator typed with what the router was actually doing.

Here is how that looked in a real model. The Network Configuration Protocol (NETCONF), from 2006, had datastores for configuration (`running`, `candidate`, `startup`), but operational state was never defined as a datastore. So a model had to describe each object twice. The standard interfaces model, `ietf-interfaces` (RFC 7223, first revision 2014), had one tree, `/interfaces`, for what you configure, and a second, `/interfaces-state`, with every interface listed again for what the router reports. A program comparing "what I asked for" with "what is happening" had to look in two trees.

RFC 8342 (March 2018) called configuration and state in separate branches "operationally complicated". **Its decision: define each object once in the YANG schema, and let it appear in different datastores**, so `running` holds what you set and `operational` holds what is true, at the same path. RFC 8343, the same month, deprecated `/interfaces-state`: its state now sits under `/interfaces`, read from `operational`. That is the split the rest of this Part teaches.

RFC 8342's Objectives section gives two more reasons beyond the complexity. The relationship between the two branches was not machine readable, and filter expressions had to be written differently for configuration and for the related state. The section also explains why the two values differ at all: interactions with hardware, with protocols or other devices, or simply the time a change takes to reach the software and hardware ([RFC 8342 §2](https://www.rfc-editor.org/rfc/rfc8342.html#section-2)).

```show
title: One interface described twice, then once
text: "The interfaces model before and after NMDA, cut to one interface and two leaves (RFC 7223, RFC 8342 §2, RFC 8343 §1.1)."
simplifies: "One interface and two leaves of ietf-interfaces; the real models have dozens of leaves, and SR Linux's own model has the same one-tree shape."
stage:
  nodes:
    prog: {at: [40, 140], kind: host, label: your program}
    ifs: {at: [260, 30], icon: "📄", label: /interfaces}
    ifst: {at: [260, 250], icon: "📄", label: /interfaces-state}
    rtr: {at: [480, 140], kind: router, label: router}
  links:
    - prog-ifs
    - prog-ifst
    - ifs-rtr
    - ifst-rtr
tables:
  "interface eth0":
    columns: [leaf, where a program reads it]
    rows: []
simulate:
  - caption: "Before NMDA, ietf-interfaces (RFC 7223) puts what you configure in one tree, /interfaces."
    send: [{path: [prog, ifs, rtr], label: "enabled: true"}]
    ports: {ifs:prog: {text: configuration, tone: info}}
    tables: {"interface eth0": {set: [[enabled, /interfaces]]}}
  - caption: "What the router reports lives in a second tree, /interfaces-state, which lists every interface again. Operational state is not a datastore at all."
    send: [{path: [rtr, ifst, prog], label: oper-status}]
    ports: {ifst:prog: {text: eth0 again, tone: warn}}
    tables: {"interface eth0": {set: [[oper-status, /interfaces-state]]}}
  - caption: "RFC 8342, March 2018: separate branches are operationally complicated. Each object is defined once, and appears in more than one datastore."
    ports: {ifs:prog: {text: running, tone: ok}, ifs:rtr: {text: operational, tone: ok}}
    tables: {"interface eth0": {set: [[enabled, "/interfaces (running)"]]}}
  - caption: "RFC 8343, the same month: /interfaces-state is deprecated. What you set and what is true now sit at the same path, in running and operational."
    send: [{path: [rtr, ifs, prog], label: oper-status, color: "#2b8a3e"}]
    links: {ifst:prog: blocked}
    ports: {ifst:prog: {text: deprecated, tone: bad}}
    tables: {"interface eth0": {set: [[oper-status, "/interfaces (operational)"]]}}
```

RFC 8342 fixed that with NMDA. It splits the router's YANG tree into separate **datastores**, each with one clear job:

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

<details class="deeper"><summary>Going deeper: startup, and what survives a reboot</summary>

The table above has a fifth name in its second row: `startup`. It answers a question that every
router owner eventually asks the hard way: "I committed that change last week. Why is it gone after
the reboot?"

RFC 8342 §5.1.1 describes `startup` as optional. It "is only present on devices that separate the
startup configuration from the running configuration datastore." On those devices, "At boot time,
the device loads the saved startup configuration into <running>." So `running` is what the router
uses now, and `startup` is what it will use after its next restart. They are allowed to differ, and
they often do.

NETCONF (RFC 6241 §8.7.1) spells out the consequence. On a device with a distinct startup datastore,
changes to `running` "will not be automatically copied to the startup configuration." The client
must save on purpose, with an explicit `<copy-config>` from `running` to `startup`. Until then, a
reboot quietly undoes every commit since the last save.

SR Linux works the same way, with its own names. The Nokia documentation describes:

- **`save startup`**: copies the running configuration to the startup file,
  `/etc/opt/srlinux/config.json`. This file is what the router loads when it boots.
- **`commit stay save`**: commits the candidate, saves the result to startup, and keeps you in
  candidate mode. It is the commit and the save in one step.

Neither step is automatic. That separation is useful. A change can run for a while in `running`;
if it misbehaves, a reboot is a last-resort way back to the saved state. But it is also a trap for
automation. A pipeline that pushes a change, checks it and stops has left the router one power cut
away from losing it. So a change plan has to say where the configuration survives a restart: in a
deliberate save to startup, or in intent files that a pipeline can push again. In
`auto-config-as-code` the intent file on `ci` is the source of truth, which is the second answer.

The labs in this module are throwaway runs, and none of their steps saves to startup. On a real
router you would decide when to save as part of the change plan.

</details>

### Why `intended` and `operational` can still disagree

A commit can succeed and `intended` and `operational` (`state`) can still differ. That difference is some of the most useful evidence in a network:

- **Physical reality.** You set `admin-state: enable` in `running`, so `intended` says the port should be up. If the fiber is unplugged, `operational` reports `oper-state: down`. SR Linux adds a leaf, `oper-down-reason`, that says why.
- **Pre-provisioning.** You can configure interfaces for a line card before the card is in the chassis. The configuration sits in `running` and `intended`, but `operational` leaves those ports out until the card boots.
- **Protocol convergence.** You configure a BGP neighbor in `running`. `operational` shows `session-state: active` until the remote peer completes the Transmission Control Protocol (TCP) handshake.

That is why automation follows a two-step rule: **write to `running`, then verify against `operational` (`state`)**.

<details class="deeper"><summary>Going deeper: remnant, missing and system-controlled: the gaps RFC 8342 names</summary>

The three examples above are not just practical folklore. RFC 8342 §5.3 names, one by one, the ways
`operational` is allowed to differ from `intended`, and explains why. Three of them are worth knowing
by name.

**Remnant configuration (§5.3.1).** The section opens with a general warning: "Changes to
configuration may take time to percolate through to <operational>." While that happens,
`operational` "may contain nodes for both the previous and current configuration". You delete
something, but the router can't let go of it at once. The remnant "persists until the system has
released resources used by the newly deleted configuration", and the RFC's examples of such
resources are network connections, memory allocations and file handles. Appendix C.2.3 of the RFC
walks through it with a BGP peer being removed.

For a short time, then, a script that deletes and immediately checks for absence may still see the
old value and wrongly decide the delete failed.

The same section adds a subtle point: the model's own rules (`must`, `leafref`) "cannot be relied
upon for <operational>". A remnant was valid under the old configuration and may break a rule under
the new one. So a program reading `operational` must tolerate data that would never pass a commit.

**Missing resources (§5.3.2).** This is the pre-provisioning case. The RFC deliberately allows
configuration "for missing resources to exist in <running> and <intended>", and says that data
"appears in <intended> but does not appear in <operational>." The design choice matters: the router
accepts configuration for a line card that isn't there yet, instead of refusing it. When the card
is inserted, the configuration is already waiting. The price is that `intended` lists ports that
`operational` doesn't know.

**System-controlled resources (§5.3.3).** Some things exist because the device controls them, not
because you configured them. A physical port is an everyday example. The RFC says such data "appears
in (and disappears from) <operational> dynamically". If matching configuration is already in
`intended` when the resource appears, the system tries to apply it, and the configuration shows up in
`operational` eventually, if that succeeds. So `operational` can show an interface you never wrote a
line about, and lose it when the hardware goes away. This is also where the `system` origin in the
next fold comes from.

Put together, these rules change how a good check is written:

- **Wait, then compare.** Because changes "percolate", read `operational` again over a short time
  limit, rather than once, straight after the commit. The closed-loop validation in
  `auto-reading-config-as-code` is where this module builds such checks.
- **Compare the right sets.** Expect `operational` to have extra entries (system-controlled) and
  missing entries (missing resources). A useful check asks "is every entry I configured here, and in
  the state I expect?", not "are the two trees equal?".
- **Treat a lingering value after a delete as a question, not a failure.** Read again before
  deciding.

</details>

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
text: "On r1 of a throwaway auto-yang run: a commit enables ethernet-1/2, and later its link goes down, as if the cable were pulled."
simplifies: "One leaf per datastore. The pulled cable is the lab's link set down (labctl link), not a real fiber."
scene:
  type: table
  from: "throwaway run of auto-yang, SR Linux v25.10.1: diff, commit now, info flat from running / state"
tables:
  "r1: interface ethernet-1/2":
    columns: [datastore, what it says]
    rows:
      - [candidate (draft), "admin-state disable"]
      - [running (intended), "admin-state disable"]
      - [state (operational), "oper-state down (admin off)"]
simulate:
  - caption: "Before: running has the port switched off, and state says down for that reason (port-admin-disabled). The program edits the draft (candidate): diff shows - admin-state disable, + admin-state enable. Nothing live changes yet."
    tables: {"r1: interface ethernet-1/2": {set: [[candidate (draft), "admin-state enable"]]}}
    mark: {"r1: interface ethernet-1/2": {candidate (draft): info}}
  - caption: "commit now passes validation and makes the draft the running configuration in one step. Intended now says the port should be up."
    tables: {"r1: interface ethernet-1/2": {set: [[running (intended), "admin-state enable"]]}}
    mark: {"r1: interface ethernet-1/2": {running (intended): ok}}
  - caption: "The link is plugged in, so the operational datastore agrees: oper-state up."
    tables: {"r1: interface ethernet-1/2": {set: [[state (operational), "oper-state up"]]}}
    mark: {"r1: interface ethernet-1/2": {state (operational): ok}}
  - caption: "Now the cable is pulled. Running still says enable, because nobody changed the configuration. State says down, because the layer below is down (lower-layer-down). Verify against state, not the commit status."
    tables: {"r1: interface ethernet-1/2": {set: [[state (operational), "oper-state down (link down)"]]}}
    mark: {"r1: interface ethernet-1/2": {running (intended): ok, state (operational): bad}}
```

```quiz
question: "A BGP neighbor is committed to running, but operational shows session-state active. Is something wrong with the commit?"
choices:
  - text: "No; the configuration is accepted, and the session simply hasn't come up yet"
    correct: true
    why: "Intended and operational differ while the protocol converges or if the peer never answers."
  - text: "Yes; a successful commit always brings the session up"
    why: "A commit changes configuration, not the remote peer's behavior."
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

When you commit a candidate, the router runs the change as an **atomic transaction**. Atomic means it can't be split: all of it happens, or none of it.

1. Check every leaf type, `leafref`, `must`, and `when` rule across the whole candidate.
2. If **any** rule fails, reject the whole commit. `running` is not touched.
3. If **every** rule passes, swap the candidate into `running` in one step. No half-applied state ever exists.

### Shared, private, and exclusive candidates

On a busy router, two people may edit at the same time, or a person and an automation pipeline. How their drafts interact depends on the kind of candidate:

- **Shared candidate**: every session edits the same draft. Alice stages a routing policy. Bob changes an interface description and commits. Bob has just committed Alice's unfinished policy too.
- **Private candidate**: each session gets its own draft. Alice and Bob can't commit each other's unfinished edits. If both edit the same leaf, the router must check for a conflict.
- **Exclusive candidate** (a datastore lock): one session locks the candidate. No other writer can stage edits until the lock is released.

Programs can avoid the shared draft. A gRPC Network Management Interface (gNMI) `Set` request runs as its own private transaction on the router, so nothing another session staged is swept into it.

The shared draft is not an SR Linux oddity. NETCONF's own candidate works the same way: RFC 6241
§8.3.1 says "The candidate configuration can be shared among multiple sessions," and advises a client
to lock it before changing it, because other sessions may be changing it too. If a client decides
not to commit, `<discard-changes>` (§8.3.4.2) resets the candidate to the current running
configuration. SR Linux's `discard now`, used in `auto-yang`, is the same idea at the command line.
The lesson is general: whenever a draft is shared, either take a lock or make sure the draft is
yours alone.

<details class="deeper"><summary>Going deeper: what a gNMI Set promises, and how SR Linux keeps it private</summary>

"Set runs as its own transaction" is a strong statement, so it is worth seeing exactly what the
gNMI specification promises, and what SR Linux does to keep that promise.

**The promise in the specification.** gNMI specification §3.4.3 treats every `SetRequest` as one
transaction: "either all modifications within the request are applied, or the target MUST rollback
the state changes." §3.4.7 repeats it from the failure side: if any one operation fails, the target
"MUST NOT apply any of the specified changes". That is the same all-or-nothing rule as a candidate
commit, packed into one message.

**The order inside one request.** A single `SetRequest` can hold several kinds of operation. The
specification fixes the order in which the router processes them: deletes first, then replaces,
then updates (§3.4.3 also places the newer `union_replace` before `replace`). That rule is what makes a "clean slate" change safe:
one request can delete a subtree and write a fresh copy of it, and because the whole request is
one transaction, the router can never be left with the subtree deleted but not yet rewritten.

**How SR Linux implements it.** The Nokia gNMI documentation describes the machinery. For each
request, the gNMI server opens a **private exclusive candidate** named `gnmirpc-<n>`. The number
starts at 1 and goes up by one for every request, and it starts again when the server restarts.
Private means nothing else staged on the router leaks in. Exclusive means nobody else can change the
configuration while the request is being applied. The documentation also gives the other side of
that lock: "If another exclusive session is already active, any attempted gNMI updates fail with an
error." So a person sitting in `enter candidate exclusive` blocks every automated Set until they
leave.

**What it means for your programs.** Three rules follow:

- **Changes that belong together go in one request.** Nokia's documentation says this directly.
  Two separate Sets are two transactions: the first can succeed and the second fail, and then the
  router is half changed, the very problem the model was meant to solve.
- **A failed Set changed nothing.** You can fix the request and send it again, without first
  cleaning up a partial change.
- **A Set error may not be your fault.** If someone holds an exclusive candidate, a valid request
  fails. A good pipeline reports that clearly and retries later, rather than treating it as a
  broken change.

The command line's private candidate behaves a little differently, because a person can take
minutes or hours over an edit. It keeps a **baseline**, a copy of `running` from when you entered.
If someone else commits meanwhile, the baseline goes stale (SR Linux shows `!` in the prompt). At
your commit, or when you run `baseline update`, SR Linux takes a fresh copy of `running`, re-applies
your changes, and warns or errors for each conflict. A gNMI Set doesn't need any of that: its
private candidate lives only for the length of one request.

</details>

```show
title: A shared candidate commits someone else's draft
text: Two sessions edit r1's shared candidate, one after the other, on a throwaway auto-yang run.
simplifies: Alice and Bob are two sr_cli sessions run as the same user. The terminal shows Bob's session; his diff is printed in full.
scene:
  - type: lanes
    from: "throwaway run of auto-yang, SR Linux v25.10.1: two sessions on r1, then info from running"
    lanes: [{alice: "session 1: Alice"}, {bob: "session 2: Bob"}, {running: running config}]
    slots: [{stage: 1. Alice stages}, {edit: 2. Bob edits}, {commit: 3. Bob commits}]
  - {type: terminal, host: "r1 (SR Linux), Bob's session", prompt: "#", from: "throwaway run of auto-yang, SR Linux v25.10.1"}
simulate:
  - caption: "Alice enters the shared candidate and stages a policy, alice-draft, that rejects every route. She hasn't finished reviewing it, so she leaves without committing."
    pins: {now: stage}
    mark: {alice.stage: {text: "+ policy alice-draft", tone: info}, running.stage: {text: unchanged, tone: muted}}
  - caption: "Bob enters candidate mode and sets a description on ethernet-1/1. His diff shows Alice's policy too: they share one draft."
    pins: {now: edit}
    mark: {bob.edit: {text: "diff: both edits", tone: warn}}
    run:
      cmd: diff
      out: |2
              routing-policy {
        +         policy alice-draft {
        +             default-action {
        +                 policy-result reject
        +             }
        +         }
              }
              interface ethernet-1/1 {
        +         description bob-change
              }
      hl: {"policy alice-draft": bad, "description bob-change": info}
  - caption: "Bob runs commit now. The whole shared candidate goes live, so running now holds alice-draft as well as bob-change."
    pins: {now: commit}
    mark: {bob.commit: {text: committed, tone: ok}, running.commit: {text: alice-draft is live, tone: bad}, alice.commit: {text: never committed, tone: warn}}
    run:
      cmd: commit now
      out: All changes have been committed. Leaving candidate mode.
  - caption: "Reading running confirms it: Alice's unreviewed policy is configured. enter candidate private, or one gNMI Set per transaction, keeps each change to its author."
    run:
      cmd: info from running routing-policy policy alice-draft
      out: |2
            default-action {
                policy-result reject
            }
      hl: {"policy-result reject": bad}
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

- **Native vendor models** (for example, Nokia `srl_nokia-*`): designed with the operating system itself. They cover every feature the platform has, with no translation between the model and the software.
- **OpenConfig models** (`openconfig-*`): vendor-neutral models maintained by network operators. They cover common features such as interfaces, BGP, and network instances, so one automation script can use the same paths on several vendors.
- **Internet Engineering Task Force (IETF) models** (`ietf-*`): standards-track models such as `ietf-interfaces` (RFC 8343) and `ietf-yang-library` (RFC 8525). They are widely used with the Network Configuration Protocol (NETCONF) and for system information.

The trade-off is coverage versus portability. Native models expose every platform setting at once. OpenConfig lets a team with several vendors reuse paths, at the cost of the odd vendor-specific deviation or extension.

<details class="deeper"><summary>Going deeper: OpenConfig's config and state containers, an answer from before NMDA</summary>

If you open an OpenConfig model after reading this lesson, one thing looks odd at first. Almost
every branch has two small containers side by side, named `config` and `state`, and the same leaf
names appear in both. A path from the gNMI path conventions shows the shape:
`/interfaces/interface[name=Ethernet1/2/3]/state/counters`. Why build a tree like that, when NMDA
says "define each object once"?

The answer is timing. OpenConfig's layout was written up in 2015, in an Internet-Draft called
`draft-openconfig-netmod-opstate` by operators from BT and Google. That was three years before RFC
8342. The authors faced the same problem NMDA later solved: an operator needs to know whether the
configuration the router is *using* matches the configuration they *asked for*. Their draft names
three kinds of data:

- **Intended configuration**: the writable data that "represents the state that the network
  operator intends the system to be in."
- **Applied configuration**: read-only data saying what the device is actually running, as reported
  by its software or hardware.
- **Derived state**: read-only data "generated as part of the system's own interactions", such as
  negotiated link settings and counters.

Their solution was to put the split **inside the tree**. The `config` container holds the intended
value. The `state` container holds a read-only copy of every configurable leaf (the applied value),
plus the derived state. The draft wanted the separation "at leaves of the model", so the intended
and applied values of one setting sit next to each other at predictable paths.

NMDA chose the other direction: one tree, and the split **between datastores**. Both designs answer
the same question, "did my change take effect?":

| Question | OpenConfig layout | NMDA layout |
|---|---|---|
| What did I ask for? | read `.../config/description` | read `description` from `running` |
| What is in use? | read `.../state/description` | read `description` from `operational` |
| Counters, oper status | under `.../state/...` | `config false` leaves in `operational` |

So if a lesson or a colleague says "read the state leaf", check which layout they mean. On an
OpenConfig path it is a container in the tree; on an NMDA model such as SR Linux's native one, it is
a datastore you read the same path from.

A router can carry both families at once. The Nokia gNMI documentation says SR Linux "intrinsically
links all origins", so a change made through one model shows up in the other. A single Set may even
mix OpenConfig with native paths; SR Linux applies the OpenConfig part first, then the native part,
and treats the whole request as one transaction. That is what makes the mixed approach in the
"Check your understanding" question below practical: OpenConfig for the common features, native
paths for the rest, on the same box.

</details>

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

<details class="deeper"><summary>Going deeper: how a model changes between releases without breaking you</summary>

Routers get software upgrades, and every upgrade can bring new revisions of its YANG modules. A
script written last year against one revision must keep working against the next. YANG's answer is
a strict set of rules for what a new revision may change. RFC 7950 §11, "Updating a Module", writes
them down for published modules.

**Every published change gets a new date.** The RFC says a new `revision` statement "MUST be
included" for any published change. That is why the `revision` line in the example module matters:
a client can compare the revision a router reports in its YANG library with the one it was tested
against.

**Some changes are allowed, because old clients can't tell the difference.** In short, a new
revision may *add* and *loosen*, but not *take away* or *tighten*. The allowed list includes, among
others:

- new `enum` values or new bits, as long as the existing ones keep their values and positions;
- a wider range, length or pattern, such as an MTU range that grows;
- a `default` on a leaf that had none, or a `must` or `when` rule that is removed or relaxed;
- `mandatory true` changed to `false`, or `min-elements` and `max-elements` loosened;
- new data nodes, as long as they don't add mandatory nodes to existing ones or at the top level
  (unless they depend on a new `feature`).

Everything else counts as a change of meaning. For that, the RFC asks for "a new definition with a
new identifier": a new leaf with a new name, rather than the old one quietly changing. Its own
example of a forbidden change: an `int8` type "cannot be replaced by an int16, since the syntax
would change." And a module's name never changes.

**Old definitions are retired, never deleted.** RFC 7950 §7.21.2 gives every definition a
`status`:

- `current`: valid and in use.
- `deprecated`: outdated, but still allowed to be implemented "to foster interoperability with
  older/existing implementations".
- `obsolete`: "SHOULD NOT be implemented and/or can be removed from implementations".

§11 adds that "Obsolete definitions MUST NOT be removed from published modules". The text stays in
the module, so an old client can still find out what a name used to mean.

You have already seen these rules at work in this lesson. When NMDA arrived, `/interfaces-state` was
not deleted from `ietf-interfaces`. RFC 8343 marked it `deprecated`, and moved the state leaves under
`/interfaces`. Old clients reading `/interfaces-state` could keep going on servers that still offered
it, while new clients used the new layout.

Two practical warnings for automation:

- **"Allowed" doesn't mean "harmless to your script".** A new `enum` value is a legal change. A
  script that assumes it knows every possible value of `oper-state` will meet one it has never seen.
  Write code that handles an unknown value on purpose, for example by logging it and failing the
  check clearly.
- **These rules bind standard modules; vendors set their own policy.** RFC 7950 §11 describes how a
  published module should evolve. A vendor's native models follow whatever rules that vendor
  chooses. Before an upgrade, compare the module revisions the router reports with the ones your
  scripts were tested on, and read the release notes for changed paths.

</details>


```show
title: "Which families r1 speaks"
text: "Names from r1's own answers in auto-gnmi: two IETF modules from its Capabilities list, and the native module behind an interface path."
simplifies: "Three of the 294 models r1 listed; OpenConfig is a separate set of models that a router may load as well."
scene: {type: table, from: "auto-gnmi, gnmic capabilities and get against SR Linux r1 (lab output)"}
tables:
  models:
    columns: [module, family, what it covers]
    rows:
      - [srl_nokia-interfaces, native (Nokia), every SR Linux interface setting]
      - [ietf-yang-library, IETF (RFC 8525), the models r1 implements]
      - [ietf-netconf-monitoring, IETF, NETCONF sessions and schemas]
simulate:
  - caption: "The Get answer's path starts srl_nokia-interfaces: the native model, which covers every setting the platform has."
    mark: {models: {srl_nokia-interfaces: info}}
  - caption: "Capabilities also lists IETF standards-track modules. ietf-yang-library is the model about models: which modules, revisions and deviations r1 implements."
    mark: {models: {ietf-yang-library: ok, ietf-netconf-monitoring: info}}
  - caption: "The trade-off: native paths reach everything on one vendor; vendor-neutral OpenConfig or IETF paths work across vendors, once you have read each one's deviations."
    mark: {models: {srl_nokia-interfaces: warn}}
```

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

```quiz
question: "A standard module's next revision wants to retire an old leaf. What do the YANG update rules allow?"
choices:
  - text: "Mark it deprecated or obsolete, and keep the definition in the module"
    correct: true
    why: "RFC 7950 §11: status may move from current to deprecated or obsolete, and obsolete definitions must not be removed from published modules."
  - text: "Delete it from the module in the new revision"
    why: "Published definitions are never removed; old clients must still be able to look them up."
  - text: "Change its type from int8 to int16 instead"
    why: "That changes the syntax, which RFC 7950 §11 forbids; a change of meaning needs a new identifier."
```

## What goes wrong and how you see it

- **Broken `leafref` on commit.** An operator binds a subinterface to a routing instance before creating the subinterface, or misspells its name. Validation rejects the whole transaction and names the path and the missing target. `running` stays unchanged.
- **Writing to a `config false` path.** A script tries to set `oper-state` or a counter. The schema marks the leaf `config false`, so the router rejects the edit before it reaches a datastore.
- **Checking only the commit status.** A script treats "commit succeeded" as proof that a link works. Comparing `running` (`admin-state: enable`) with `state` (`oper-state: down`) shows the mismatch at once.
- **Shared-candidate collision.** An engineer leaves unreviewed edits in a shared candidate, and an unrelated commit pushes them live. Private candidates or API transactions prevent this.
- **A Set fails for a reason outside the request.** On SR Linux, a person holding an exclusive candidate makes every gNMI update fail with an error until they leave. The request itself was fine; retry it once the lock is gone.
- **A committed change vanishes after a reboot.** Commits change `running`, and the router boots from `startup`. On SR Linux, nothing reaches the startup file until `save startup` (or `commit stay save`).


```show
title: "A broken leafref, caught before running changes"
text: "A typo binds ethernet-1/9.0, which doesn't exist, in a throwaway auto-config-as-code run. The check runs before the commit."
simplifies: "One of the four failures above, from the closed-loop example in auto-reading-config-as-code; the output is as printed."
scene: {type: terminal, host: "r1 (sr_cli)", prompt: "#", from: "throwaway run of auto-config-as-code, SR Linux v25.10.1"}
simulate:
  - caption: "The candidate binds a subinterface that has no target. commit validate checks the whole transaction against the schema."
    run:
      cmd: commit validate
      out: |
        At line 3: Error in /network-instance[name=default]/interface[name=ethernet-1/9.0]:
            subinterface ethernet-1/9.0 not found
        Error: Validate failed
      hl: {"subinterface ethernet-1/9.0 not found": bad}
  - caption: "The error names the path and the missing target, and running never changed: the whole transaction is rejected, not lines 1 to 2 of it."
    run:
      hl: {"Validate failed": warn}
```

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

## Summary

- A data model is a contract a program can read. It names every setting and counter, gives each an
  exact type, and states the rules that connect them.
- A YANG tree is built from containers, lists, leaves and leaf-lists, and a flag on each node says
  whether it is configuration you can write or state the router fills in.
- Every configuration list has a key, so a path names exactly one entry. The same leaf is written
  slightly differently inside a model, in gNMI and in a RESTCONF address.
- Validation checks types and ranges, references to other entries, and rules across fields before
  anything reaches forwarding. It can't catch a valid setting that is a bad idea.
- NMDA defines each object once and lets it appear in several datastores, so what you asked for and
  what is true sit at the same path.
- Intended and operational can differ after a good commit: a cable is unplugged, a card is missing,
  or a session has not come up yet. Automation writes to running, then verifies against operational.
- A commit is atomic: if any rule fails, running is not touched.
- A shared candidate mixes everyone's edits into one commit. A private or exclusive candidate, or a
  single gNMI Set, keeps your change separate.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Module | One file of a YANG model, with its own unique namespace | Inside a YANG 1.1 tree |
| List and key | A table of entries with the same shape, each named uniquely by its key | Inside a YANG 1.1 tree |
| Leaf | One named, strictly typed value at the tip of a branch | Inside a YANG 1.1 tree |
| Config flag | Marks a node as writable configuration or read-only state | Inside a YANG 1.1 tree |
| Path | The unambiguous route from the root to a value, with a key at every list level | Worked example: reading a YANG path |
| Leafref | A leaf whose value must match an entry that exists elsewhere in the tree | Schema validation: types, leafref, must, and when |
| Running | The active configuration the router has accepted | NMDA datastores: keeping drafts, intent, and reality apart |
| Intended | Running after templates are applied and inactive nodes are removed | NMDA datastores: keeping drafts, intent, and reality apart |
| Operational | The live truth: configuration in use plus all state; SR Linux calls it state | NMDA datastores: keeping drafts, intent, and reality apart |
| Atomic transaction | A change that can't be split: all of it happens or none of it | Transactions and candidate concurrency |
| Private candidate | A draft that belongs to one session only | Shared, private, and exclusive candidates |
| OpenConfig models | Vendor-neutral models maintained by network operators | Native, OpenConfig, and IETF YANG models |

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
- `auto-config-as-code`: diffing declarative JSON intent files against the `running` datastore while ignoring `config false` operational fields.

## Reference

- M. Bjorklund (Tail-f Systems), editor, ["RFC 6020: YANG - A Data Modeling Language for the Network Configuration Protocol (NETCONF)"](https://www.rfc-editor.org/rfc/rfc6020.html), October 2010: §6 (syntax similar to SMIng and C, chosen for readability) (Introduction).
- M. Bjorklund, editor, [RFC 7950](https://www.rfc-editor.org/rfc/rfc7950.html), August 2016: abstract (a maintenance release addressing ambiguities and defects, a small number of backward incompatibilities) (Introduction); §6.4 (YANG relies on XPath 1.0; XPath numbers are double-precision, so some 64-bit values can't be represented exactly) (Going deeper: XPath).
- [IETF Datatracker, netmod working group history](https://datatracker.ietf.org/wg/netmod/history/): group started April 2008 (Introduction).
- J. Clark and S. DeRose, editors, ["XML Path Language (XPath) Version 1.0"](https://www.w3.org/TR/1999/REC-xpath-19991116/), W3C Recommendation, 16 November 1999 (Going deeper: XPath).
- L. Lhotka, ["RFC 7951: JSON Encoding of Data Modeled with YANG"](https://www.rfc-editor.org/rfc/rfc7951.html), August 2016: §1 (YANG 1.1 defines only XML encoding; RESTCONF supports XML and JSON) (Going deeper: JSON).
- M. Bjorklund, J. Schoenwaelder, P. Shafer, K. Watsen, R. Wilton, front matter of RFC 8342 (authors and organizations), and its §2 Objectives (relationship between branches not machine readable, different filter expressions, reasons configuration and operational values differ) (Introduction; NMDA datastores).
- M. Bjorklund et al., ["RFC 8342: Network Management Datastore Architecture (NMDA)"](https://www.rfc-editor.org/rfc/rfc8342.html), March 2018: objects modeled twice in the original datastore model, separate branches "operationally complicated", objects defined once with instances in several datastores (§2); operational state not defined as a datastore before (§4) (NMDA datastores).
- M. Bjorklund, ["RFC 8343: A YANG Data Model for Interface Management"](https://www.rfc-editor.org/rfc/rfc8343.html), March 2018: obsoletes RFC 7223 (module first revision 2014-05-08); the `/interfaces-state` subtree deprecated, its `config false` nodes now under `/interfaces` (§1.1, §5) (NMDA datastores).
- [RFC 7951 §4, §5, §6.1, §6.8, §6.9](https://www.rfc-editor.org/rfc/rfc7951.html): JSON encoding of YANG data: module-qualified names, containers and lists, 64-bit and `decimal64` numbers as strings, `identityref`, `empty` as `[null]`.
- [RFC 7950](https://www.rfc-editor.org/rfc/rfc7950.html): YANG 1.1. §7.5–§7.8 and §7.21.1 (container, leaf, leaf-list, list and key, `config`); §7.1.3–7.1.9, §7.3, §7.12–7.13, §7.17, §7.18, §7.20.1, §7.20.3 (namespace, prefix, import, revision, typedef, grouping and uses, augment, identity, feature and deviation, for What a module looks like); §7.5.3, §7.21.5, §8.3.3, §9, §9.9 (`must`, `when`, validation of the whole datastore, built-in types, `leafref`); §10.1.1, §10.3.1 (the `current()` and `deref()` XPath functions); §7.7.7 (`ordered-by system`, the default, and `ordered-by user`; ignored for state data), §7.8.2 (key leaves must be given values at creation, their defaults and `mandatory` ignored; key required only for configuration lists), §7.8.3 (`unique`); §9.13, §9.13.4 (`instance-identifier`: prefixes on every node, key predicates, the two-key and keyless examples); §7.21.2 (`status` current, deprecated, obsolete); §11 (updating a module: new revision required, allowed changes, `int8` to `int16` forbidden, obsolete definitions never removed).
- [RFC 8342 §5](https://www.rfc-editor.org/rfc/rfc8342.html#section-5): NMDA datastores. §5.1.1–§5.1.4 and §5.3 (`<intended>` is read-only); §5.1.1 (`<startup>` optional, loaded into `<running>` at boot); §5.3.1 (remnant configuration: changes percolate, resources such as connections and file handles, constraints not reliable in `<operational>`); §5.3.2 (missing resources); §5.3.3 (system-controlled resources); Appendix C.2.3 (removing a BGP peer); §5.3.4 (origin annotations in `<operational>`: intended, dynamic, system, learned, default, unknown).
- [RFC 8525](https://www.rfc-editor.org/rfc/rfc8525.html): YANG library.
- [RFC 6991](https://www.rfc-editor.org/rfc/rfc6991.html): `ietf-inet-types`, home of the `ipv4-prefix` type used in the example module.
- [RFC 8343](https://www.rfc-editor.org/rfc/rfc8343.html): `ietf-interfaces`; the interface `type` leaf is an `identityref` with base `interface-type`.
- [RFC 6241 §7.5, §8.3, §8.4](https://www.rfc-editor.org/rfc/rfc6241.html#section-8.4): NETCONF `<lock>`, the candidate capability with `<commit>`, and confirmed commit with its 600-second default timeout. §8.3.1 (the candidate can be shared among sessions; lock it first), §8.3.4.2 (`<discard-changes>`), §8.7.1 (distinct startup: changes to running are not copied automatically; `<copy-config>` saves them).
- [RFC 8526 §3.1](https://www.rfc-editor.org/rfc/rfc8526.html#section-3.1): NMDA operations `<get-data>` and `<edit-data>`.
- J. Schoenwaelder, ["RFC 3535"](https://www.rfc-editor.org/rfc/rfc3535.html), May 2003, the report of the 2002 Internet Architecture Board network management workshop: §3 operator requirements, including no reordering of data such as access control lists so text tools work (requirement 10).
- [RFC 8040 §3.3, §3.5.3](https://www.rfc-editor.org/rfc/rfc8040.html#section-3.5.3): RESTCONF `{+restconf}/data` (combined configuration and state); encoding a path in the URL: module names, `list=key`, comma-separated keys, percent-encoding; keyless non-configuration lists may not be addressable.
- [OpenConfig gNMI path conventions](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-path-conventions.md): `PathElem` with `name` and `key` map, keys as strings whatever their schema type, `*` wildcards and omitted keys, the `/interfaces/interface[name=Ethernet1/2/3]/state/counters` example.
- [OpenConfig gNMI Specification §3.4.3, §3.4.7](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md): a `SetRequest` is one transaction, applied whole or rolled back; deletes, then replaces, then updates.
- [Nokia SR Linux 25.7 System Management: gNMI](https://documentation.nokia.com/srlinux/25-7/books/system-mgmt/gnmi.html): each Set in a private exclusive candidate `gnmirpc-<n>` (counter from 1, reset at server restart); fails while another exclusive session is active; changes that belong together in one SetRequest; mixed OpenConfig and native origins, OpenConfig applied first, origins linked.
- R. Shakir, A. Shaikh, M. Hines, ["Consistent Modeling of Operational State Data in YANG" (draft-openconfig-netmod-opstate-01)](https://datatracker.ietf.org/doc/html/draft-openconfig-netmod-opstate-01), July 2015, expired individual draft: intended configuration, applied configuration, derived state; `config` and `state` containers at the leaves of the model.
- [OpenConfig gNMI Specification §3.2](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md): Capabilities (supported models and encodings).
- [Nokia SR Linux 25.10 Configuration Basics: Configuration management](https://documentation.nokia.com/srlinux/25-10/books/config-basics/configuration-management.html): shared, private and exclusive candidates; private is the default for gNMI clients; baseline, stale-baseline `!`, `baseline update` and per-conflict warnings or errors; `save startup` to `/etc/opt/srlinux/config.json`; `commit stay save`.
- [SR Linux data center fabric blueprint: Fabric management (community guide, not Nokia documentation)](https://jerrodgerth.github.io/dc-blueprint/mgmt/mgmt-cli): YANG validation followed by application validation at commit.
