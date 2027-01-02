# Configuration analysis: what Batfish answers without touching a router

## Introduction

**Where the module stands.** `ntest-primer` told the story of testing a network change: tests that ask the
network a question, pre-checks and post-checks, intent tests and a twin. This lesson adds a
tool of a different kind, and compares it with them.

**What it is, and the problem it solves.** Every test in `ntest-primer` asks a running network a question: the real one, or a twin. That has a
cost. Something has to run, the answer is only about the packets you actually sent, and a ping proves one
path for one packet at one moment.

**Configuration analysis** works the other way round. It reads the configuration files, builds a model
of what each router would do with them, and computes from the model what the whole network would do:
which sessions would come up, which routes each router would install, and what would happen to any packet you can describe.

No router runs. The question "can anything in 10.0.0.0/8 reach r3's web server on port 443?" is answered for
every packet that fits it, not for the one you happened to send.

Batfish is an open-source tool of this kind. Its project describes it as "an open source
network configuration analysis tool" that "finds errors and guarantees the correctness of planned or
current network configurations". "Planned" is the important word for this module: you can analyze the
configuration a change *will* produce, before it goes anywhere.

**Where it came from.** Both halves of the idea are older than Batfish. In 2005 Nick Feamster and Hari
Balakrishnan of the Massachusetts Institute of Technology published a way to find Border Gateway Protocol
(BGP) mistakes by reading configurations ([Feamster and Balakrishnan,
2005](https://www.usenix.org/conference/nsdi-05/detecting-bgp-configuration-faults-static-analysis)).

In 2012 Peyman Kazemian, George Varghese and Nick McKeown published Header Space Analysis, which treats a
packet header as nothing but a string of bits, and each network device as something that moves packets
from one point in the space of all headers to another. That made it possible to ask about every packet at
once, whatever the protocol ([Kazemian, Varghese and McKeown,
2012](https://www.usenix.org/conference/nsdi12/technical-sessions/presentation/kazemian)).

Batfish set out to get the strengths of both kinds at once. The authors of its 2015 paper came from the University of California, Los Angeles,
the University of Southern California and Microsoft Research ([Fogel et al.,
2015](https://www.usenix.org/conference/nsdi15/technical-sessions/presentation/fogel)). Why each earlier
kind of tool fell short, and the decision the paper took, open "How Batfish works", with an animation.

**Where it's used today.** Its authors wrote in 2023 that it had grown from a research prototype into a
tool used at large companies ([Brown et al., 2023](https://foci.uw.edu/papers/sigcomm23-batfish-lessons.pdf)).

**Where this lesson fits.** It is the module's second lesson, after `ntest-primer` and before the
`ntest-check` labs (`ntest-check-prepost`, `ntest-check-intent`, `ntest-check-twin`).

**What this lesson is, plainly.** It is a reading only. The labs in this module don't run Batfish: it is
not in PYITE's images, and nothing in the labs starts it or asks it anything. The examples below are
adapted from Batfish's own documentation and set in this lesson's small network, so you can see what the
tool does and decide whether your own network needs it.

## Before you start

Read `ntest-primer` first: tests, intent against configuration, pre and post checks, and a twin. This
lesson adds a different kind of tool to that picture and compares it with them.

The examples also assume that you can read a router configuration with Border Gateway Protocol (BGP)
neighbors, a route map, a prefix list and an access list, and that you know what each of them is for. The
Python is a few short calls, explained line by line.

## The big picture

The animation below asks one worry both ways, with a ping on a running network and with Batfish on the
files alone.

```show
title: "One ping against one question"
text: "The same worry, can anything in 10.0.0.0/8 reach r3's web server on port 443, asked two ways."
simplifies: "Two methods side by side; the twin and the real network's checks come later in the lesson."
scene:
  type: lanes
  lanes: [{ping: "ping / curl"}, {bf: "Batfish"}]
  slots: [{needs: needs}, {covers: packets covered}, {answer: "an empty answer means"}]
simulate:
  - caption: "A test on the network needs something running. Batfish needs only the configuration files."
    pins: {now: needs}
    mark: {ping.needs: {text: a running network, tone: info}, bf.needs: {text: config files only, tone: info}}
  - caption: "The ping tests the packets you send, one source and one moment. Batfish's reachability question considers every flow that fits the question."
    pins: {now: covers}
    mark: {ping.covers: {text: the ones you sent, tone: warn}, bf.covers: {text: every flow in the set, tone: ok}}
  - caption: "No failure seen by ping means none of your packets failed. No failing flow found by Batfish means none can fail, for the configuration as modeled."
    pins: {now: answer}
    mark: {ping.answer: {text: "none of mine failed", tone: warn}, bf.answer: {text: "none can, as modeled", tone: ok}}
```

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

Batfish began as a research answer to a choice operators were stuck with. Its authors open their 2015 paper
with an incident: a misconfiguration had caused a nation-wide outage for all of Time Warner's customers for
over an hour. Configuration errors that hurt availability, security and performance, they wrote, are common.

There were two ways to look for them, and each had a hole:

- Tools that read configuration files could warn *before* a change, but each modeled only one aspect, such
  as BGP route validity or access lists, so they missed what happened when aspects interacted.
- Tools that checked a snapshot of the data plane, the routers' actual forwarding tables, saw the combined
  effect exactly, but only *after* the bad forwarding had happened.

With the second kind, someone still had to find the guilty lines. That might not be the latest change: a
wrongly configured backup path shows itself only when the primary fails.

Both kinds had good examples, and the Introduction names one of each. What was
missing was a way to ask the second kind of question at the time of the first.

**Their decision: derive, from the configuration alone, the data plane it would produce, then analyze
that.** It is proactive like the first kind and complete like the second. Run on two large university
campus networks, it found many errors, most of which the operators confirmed, and several were fixed
within a day of being reported.

```show
title: Two half-answers, and the one Batfish took
text: "The approaches the 2015 paper compared, and what each could and couldn't do (Fogel et al., NSDI 2015, §1)."
simplifies: "Two families of earlier tools, each one box and one row; the paper's Datalog model and its three consistency checks are left out."
stage:
  nodes:
    cfg: {at: [40, 40], icon: "📄", label: configuration files}
    net: {at: [40, 230], kind: router, label: the routers}
    t1: {at: [260, 40], kind: server, label: config-file tool}
    t2: {at: [260, 230], kind: server, label: data-plane checker}
    bf: {at: [470, 135], kind: server, label: Batfish}
  links:
    - {cfg-net: deployed}
    - cfg-t1
    - net-t2
    - cfg-bf
start:
  links: {cfg:bf: none}
tables:
  "finding configuration errors":
    columns: [approach, "before the change?", "sees interactions?"]
    rows: []
simulate:
  - caption: "The problem, from the paper's first lines: configuration errors are common. A recent one took down all of Time Warner's customers for over an hour."
    send: [{from: cfg, to: net, label: misconfiguration, color: "#c92a2a"}]
    ports: {net:cfg: {text: outage > 1 hour, tone: bad}}
  - caption: "Reading the configuration files: errors can be flagged before a change, but each tool models one aspect, so interactions are missed."
    send: [{from: cfg, to: t1, label: read the files}]
    ports: {t1:cfg: {text: one aspect each, tone: warn}}
    tables: {"finding configuration errors": {set: [[read the config, "yes", "no: one aspect each"]]}}
  - caption: "Checking a data-plane snapshot: every effect is visible, but only after the bad forwarding has happened."
    send: [{from: net, to: t2, label: forwarding tables}]
    ports: {t2:net: {text: only after, tone: warn}}
    tables: {"finding configuration errors": {set: [[check the data plane, "no: only after", "yes"]]}}
  - caption: "Batfish derives the data plane the configuration would produce, then analyzes it. On two campus networks most of the errors it found were confirmed, several fixed within a day (Fogel et al.)."
    links: {cfg:bf: up}
    send: [{from: cfg, to: bf, label: derive the data plane}]
    ports: {net:cfg: null, bf:cfg: {text: before + whole, tone: ok}}
    tables: {"finding configuration errors": {set: [["derive, then analyze", "yes", "yes"]]}}
```

The paper, listed on Batfish's project site, puts the method in one phrase: "faithfully deriving and then
analyzing the data plane". The steps:

1. **Parse.** Each configuration file is read by a parser for its vendor's syntax. Batfish's README lists
   the platforms it fully supports; FRR (FRRouting), Cumulus, SONiC, Juniper, Arista, several Cisco
   operating systems, Nokia and Palo Alto Networks are among them.
2. **Model.** The parsed configuration becomes one vendor-independent model per device: interfaces and
   their addresses, routing processes, route maps, access lists. From here on, a Juniper router and an
   FRR router are described the same way.
3. **Compute the data plane.** Batfish works out what the configured routing protocols would do together:
   which BGP and Open Shortest Path First (OSPF) neighbors would form, what each router would learn, and
   which routes would win. The result is every router's routing and forwarding table, as the
   configuration would produce them.
4. **Answer questions.** Each question reads the model or the data plane and returns a table.

It is a program written mostly in Java, it runs as a service, and you talk to it from Python with a
client library, pybatfish. Both are released under the Apache License 2.0. The README shows it running
from one container image, `batfish/allinone`, and gives its system requirements: for the example
notebooks, a dual-core processor and 8 GB of memory; for production networks, a quad-core processor
and 32 GB.

Two of the steps are worth a closer look, because the authors have explained them. In 2023 they
published what they had learned while turning a research prototype into a tool used at large companies
([Brown et al., 2023](https://foci.uw.edu/papers/sigcomm23-batfish-lessons.pdf)).

**Why a full parser?** Batfish's authors say that earlier tools picked a few specific elements out of the
text with regular expressions. Batfish read the whole configuration instead, because it was "motivated by
the need to extract all configuration elements that could impact the data plane state" ([Brown et al.,
2023, §2](https://foci.uw.edu/papers/sigcomm23-batfish-lessons.pdf)).

**Why a common model?** Batfish turns each vendor's text into a representation that is vendor-independent,
so the later stages work on one form. A 2005 checker that found BGP
mistakes by reading configurations describes the same benefit: when configuration languages change or new ones appear, "only the parser must be modified"
([Feamster and Balakrishnan, 2005](https://www.usenix.org/conference/nsdi-05/detecting-bgp-configuration-faults-static-analysis)).

<details class="deeper"><summary>Going deeper: why Batfish's authors replaced its first engine</summary>

The first Batfish described routing as a set of logical rules in a language called Datalog and let an
existing engine work out the consequences. That made a prototype quick to build. It also explained its
own answers, since the engine knew which rule had produced each fact.

On large real networks it became the obstacle. Some configuration features were hard to express as
rules. The engine kept every intermediate route in memory, even those that lost. And nobody could
control the order of work. BGP's best paths depend on the interior protocol's, so it is better to finish
those first; the engine might compute BGP too early and then do it all again. The authors rewrote the
routing step as ordinary Java code.

For the questions about packets, they moved to **binary decision diagrams**, a compact way of storing a
yes-or-no function of many bits, such as "is this packet permitted?". That engine went into production
in early 2018. Together, the paper reports, the new techniques made computing the data plane three
orders of magnitude faster ([Brown et al., 2023,
§3](https://foci.uw.edu/papers/sigcomm23-batfish-lessons.pdf)).

</details>

The README is emphatic that Batfish "does NOT require direct access to network devices": the core analysis
needs only the configurations, optionally with extra data such as external BGP routes or the physical links
reported by the Link Layer Discovery Protocol (LLDP).

```show
title: From files to answers
text: "pybatfish, run for real against Batfish: a snapshot of three routers' configuration files is uploaded, checked and asked one question."
simplifies: "The three files are small made-up Cisco IOS configurations (r1 to r2 to r3, one BGP session per link). The answer tables are cut to the columns this card is about."
scene: {type: terminal, host: "python3: /root/bf", prompt: ">>>", from: "batfish/allinone 2026.8.27 (pybatfish 2026.8.27.3685), throwaway three-router snapshot (Dec 22 run)"}
simulate:
  - caption: "init_snapshot uploads the folder snapshot-before, with one configuration file per router, and names the snapshot before. No router is contacted."
    run:
      cmd: bf.init_snapshot("snapshot-before", name="before", overwrite=True)
      out: "'before'"
      hl: {"'before'": info}
  - caption: "Batfish has parsed each file with its vendor's parser. fileParseStatus says all three passed, recognized as Cisco IOS, and names the router each file describes."
    run:
      cmd: bf.q.fileParseStatus().answer().frame()
      out: |2
                File_Name  Status File_Format   Nodes
        0  configs/r1.cfg  PASSED   CISCO_IOS  ['r1']
        1  configs/r2.cfg  PASSED   CISCO_IOS  ['r2']
        2  configs/r3.cfg  PASSED   CISCO_IOS  ['r3']
      hl: {"PASSED": ok, "CISCO_IOS": info}
  - caption: "From the three models it computed the sessions, the routes and the forwarding. bgpSessionStatus says which sessions would come up: one row per router and neighbor, all ESTABLISHED. Everything in the table came from the files alone."
    run:
      cmd: bf.q.bgpSessionStatus().answer().frame()
      out: |2
          Node Remote_Node  Remote_IP Established_Status
        0   r1          r2  10.0.12.1        ESTABLISHED
        1   r2          r1  10.0.12.0        ESTABLISHED
        2   r2          r3  10.0.23.1        ESTABLISHED
        3   r3          r2  10.0.23.0        ESTABLISHED
      hl: {"ESTABLISHED": ok}
```

```quiz
question: "Batfish answers questions about a network without logging in to a single device. Where do its answers come from?"
choices:
  - text: "From the data plane it computes out of the configuration files: every router's routing and forwarding table as those files would produce them"
    correct: true
    why: "Parse, model, compute the data plane, answer. Its README says it does not require direct access to network devices."
  - text: "From a copy of each router's live forwarding table, fetched over SSH"
    why: "That is the snapshot-of-the-data-plane approach its authors set out to improve on: exact, but only after the bad forwarding has happened."
  - text: "From checks on one aspect at a time, such as access lists alone"
    why: "Single-aspect tools were the other hole: they missed what happened when aspects interacted. Batfish models the protocols together."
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
  replaces any earlier snapshot of that name. Parsing and modeling happen now.

Every question is then a call on `bf.q`, and `.answer().frame()` returns its table as a pandas data
frame, which Python can filter and test like any table.

```show
title: "What init_snapshot does with a folder"
text: "The lesson's snapshot folder, and what happens to each part when the script uploads it."
simplifies: "Three configuration files and the optional folder, as in the layout above; parse and model are one step here."
scene:
  type: tree
  layout: outline
  nodes:
    - {id: net, label: "network lesson-net"}
    - {id: snap, label: "snapshot-before/", parent: net}
    - {id: configs, label: "configs/", parent: snap}
    - {id: r1, label: "r1.cfg", parent: configs}
    - {id: r2, label: "r2.cfg", parent: configs}
    - {id: r3, label: "r3.cfg", parent: configs}
    - {id: extra, label: "batfish/ (optional)", parent: snap}
    - {id: after, label: "snapshot-after/", parent: net, hidden: true}
simulate:
  - caption: "set_network names the network. Every snapshot uploaded next belongs to it."
    mark: {net: {text: set_network, tone: info}}
  - caption: "init_snapshot uploads the folder under the name before. Batfish parses each file in configs/ and builds one model per device."
    mark: {snap: {text: "name: before", tone: info}, r1: {text: parsed, tone: ok}, r2: {text: parsed, tone: ok}, r3: {text: parsed, tone: ok}}
  - caption: "The batfish/ folder holds data that isn't a device configuration, such as external BGP routes. Here it is empty."
    mark: {extra: muted}
  - caption: "A second snapshot, the network as a change would leave it, joins the same network. Differential questions compare the two."
    add: [after]
    mark: {after: {text: "name: after", tone: info}}
```

```quiz
question: "A script calls init_snapshot(folder, name='after', overwrite=True). What happens at that moment?"
choices:
  - text: "The folder is uploaded under the name after, replacing any earlier snapshot of that name, and Batfish parses and models it"
    correct: true
    why: "Parsing and modeling happen at upload. Questions asked later through bf.q read the result."
  - text: "Nothing yet: the files are read only when the first question is asked"
    why: "The lesson's walk-through says parsing and modeling happen at init_snapshot; questions come after."
  - text: "Batfish connects to the routers named in the folder and pulls their configuration"
    why: "The snapshot is the folder you give it, a configs/ folder of files; nothing is fetched from devices."
```

## First question: did it understand the files?

Analysis of a file the tool misread is worse than none, so the first questions are about the input
itself. Batfish's documentation lists three:

| Question | What it returns |
|---|---|
| `fileParseStatus` | each file, whether it parsed, and which devices it describes |
| `parseWarning` | lines the parser warned about, with the file and line |
| `initIssues` | problems found while building the snapshot, per device |

A line Batfish could not parse is a line it is not modeling. If that line is the route map your change
is about, every later answer is about a different network from yours. So a test suite built on Batfish
starts the way the primer's generated suite does: with a test of its own input, here "every file parsed,
and no warnings on the lines we care about".

```show
title: One line it didn't understand
text: "r2's outbound route map TO-R1 gets a line that Batfish's Cisco IOS parser doesn't support, set vrf BLUE. The questions about the input find it."
simplifies: "Small made-up Cisco IOS files; the answer tables are cut to the columns this card is about."
scene: {type: terminal, host: "python3: /root/bf", prompt: ">>>", from: "batfish/allinone 2026.8.27 (pybatfish 2026.8.27.3685), throwaway three-router snapshot (Dec 22 run)"}
simulate:
  - caption: "The snapshot is the same three routers, with the extra line at the end of r2's route map TO-R1."
    run:
      cmd: bf.init_snapshot("snapshot-warn2", name="warn", overwrite=True)
      out: "'warn'"
  - caption: "fileParseStatus no longer says PASSED for r2's file: it is PARTIALLY_UNRECOGNIZED. Most of the file went into the model, but not all of it."
    run:
      cmd: bf.q.fileParseStatus().answer().frame()
      out: |2
                File_Name                  Status
        0  configs/r1.cfg                  PASSED
        1  configs/r2.cfg  PARTIALLY_UNRECOGNIZED
        2  configs/r3.cfg                  PASSED
      hl: {"PARTIALLY_UNRECOGNIZED": warn}
  - caption: "parseWarning names the line: line 27 of r2's file, set vrf BLUE, with the comment This syntax is unrecognized. That line is left out of r2's model, so every later answer is about an r2 without it. If your change is that line, no later answer can show it."
    run:
      cmd: bf.q.parseWarning().answer().frame()
      out: |2
                 Filename Line          Text                      Comment
        0  configs/r2.cfg   27  set vrf BLUE  This syntax is unrecognized
      hl: {"set vrf BLUE": bad, "27": warn}
```

```quiz
question: "parseWarning lists one line on r2, inside the route map your change edits. differentialReachability shows no differences. What do you conclude?"
choices:
  - text: "Nothing yet: the line the change is about isn't in Batfish's model, so the empty diff says nothing about it"
    correct: true
    why: "Batfish answers for the network it modeled. A line it couldn't parse is missing from both snapshots, so a change to it can't show up as a difference."
  - text: "That the change is safe, because the diff is empty"
    why: "The diff compared two models that both lack the edited line; the change was never analyzed."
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
| `bgpPeerConfiguration` | every BGP neighbor as configured |

The first is the classic. A route map on r2 says `match ip address prefix-list CUSTOMERS`, and the list
was saved as `CUSTOMER`. The router may well accept that without a complaint. Batfish lists it as an
undefined reference, from the text, before anyone applies it.

What would the router do with the missing name? That is the awkward part. Batfish's authors give almost
the same example, a BGP neighbor whose route map isn't defined anywhere, and say that router vendors
don't document what happens then. So the mistake isn't only untidy: its effect can't be looked up.

These questions look humble next to "can any packet reach the server?", and the authors didn't plan them.
Batfish was built to analyze forwarding; engineers then asked it for simpler checks, which its model of the
configuration made easy to add.

The simple checks have one clear advantage, which is that they point at the mistake. If a missing route map
breaks forwarding, a list of undefined names takes you straight to it, while a packet that fails to arrive
leaves you to work backwards ([Brown et al., 2023, §3, Lesson
5](https://foci.uw.edu/papers/sigcomm23-batfish-lessons.pdf)).

```show
title: A typo that the router accepts
text: "r2's route map TO-R1 matches a prefix list called CUSTOMERS, but the list was saved as CUSTOMER. Batfish reads the files."
simplifies: "Small made-up Cisco IOS files; the answer tables are cut to the columns this card is about."
scene: {type: terminal, host: "python3: /root/bf", prompt: ">>>", from: "batfish/allinone 2026.8.27 (pybatfish 2026.8.27.3685), throwaway three-router snapshot (Dec 22 run)"}
simulate:
  - caption: "The snapshot holds r2's file with the typo: line 23 defines the prefix list CUSTOMER, and line 26, inside the route map, matches CUSTOMERS."
    run:
      cmd: bf.init_snapshot("snapshot-typo", name="typo", overwrite=True)
      out: "'typo'"
  - caption: "undefinedReferences lists every name that is used but never defined. Here it is CUSTOMERS, a prefix list that r2's route map matches on line 26."
    run:
      cmd: bf.q.undefinedReferences().answer().frame()
      out: |2
                File_Name   Ref_Name       Struct_Type                Lines
        0  configs/r2.cfg  CUSTOMERS  ipv4 prefix-list  configs/r2.cfg:[26]
      hl: {"CUSTOMERS": bad, "configs/r2.cfg:[26]": info}
  - caption: "unusedStructures lists the other half: CUSTOMER, defined on line 23 and never used. Two rows that point at the same typo, found from the text before anyone applied it."
    run:
      cmd: bf.q.unusedStructures().answer().frame()
      out: |2
             Structure_Type Structure_Name         Source_Lines
        0  ipv4 prefix-list       CUSTOMER  configs/r2.cfg:[23]
      hl: {"CUSTOMER ": warn, "configs/r2.cfg:[23]": info}
```

```quiz
question: "A route map says match ip address prefix-list CUSTOMERS, but the list was saved as CUSTOMER. Which question finds it, and when?"
choices:
  - text: "undefinedReferences, from the text alone, before anyone applies the change"
    correct: true
    why: "A name used but never defined is visible in the configuration itself; no protocol has to run."
  - text: "unusedStructures, once the change is live"
    why: "unusedStructures lists things defined but never used. The question that names a missing definition is undefinedReferences, and neither needs the change to be live."
  - text: "bgpSessionStatus, because the session goes down"
    why: "The session may stay up; the route map simply matches nothing. Only the reference check names the cause."
```

## Questions about sessions

Two questions cover BGP sessions, and the difference between them is worth knowing.

- **`bgpSessionCompatibility`** checks each configured session against the other side's configuration:
  do the addresses and autonomous system (AS) numbers on the two routers point at each other? Its answer
  gives each session a status. `UNIQUE_MATCH` means a point-to-point session "has exactly one compatible remote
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

Answering it is harder than it looks, because the question goes round in a circle. A BGP session runs over a
TCP connection, so it comes up only if packets can already pass between the two routers. But the routes
those packets follow may depend on other sessions.

Batfish therefore checks whether each session is possible again and again while it computes the data plane,
using the part it has worked out so far ([Brown et al., 2023,
§4.1](https://foci.uw.edu/papers/sigcomm23-batfish-lessons.pdf)). That is why there are two questions.
Compatibility can be read from two files side by side, while the status needs the whole network.

```show
title: Three sessions, three answers
text: "r1 peers with r2 and with r3, and r2 peers with r3. One pair is right, one has a wrong AS number, and one is blocked by an access list."
simplifies: "Small made-up Cisco IOS files; the answer tables are cut to the columns this card is about."
scene: {type: terminal, host: "python3: /root/bf", prompt: ">>>", from: "batfish/allinone 2026.8.27 (pybatfish 2026.8.27.3685), throwaway three-router snapshot (Dec 22 run)"}
simulate:
  - caption: "In this snapshot r3 gives r1's AS number as 65009 (r1 is in 65001), and r3's link to r2 has an inbound access list, FROM-R2, that drops TCP port 179, BGP, to and from r2's address."
    run:
      cmd: bf.init_snapshot("snapshot-sessions", name="sessions", overwrite=True)
      out: "'sessions'"
  - caption: "bgpSessionCompatibility checks each configured session against the other side's lines. r1 with r2 and r2 with r3 are UNIQUE_MATCH. r1 with r3 is HALF_OPEN on both ends: r3 expects AS 65009 at r1's address, so neither side has a compatible remote peer."
    run:
      cmd: bf.q.bgpSessionCompatibility().answer().frame()
      out: |2
          Node  Remote_IP Remote_AS Remote_Node Configured_Status
        0   r1  10.0.12.1     65002          r2      UNIQUE_MATCH
        1   r1  10.0.13.1     65003        None         HALF_OPEN
        2   r2  10.0.12.0     65001          r1      UNIQUE_MATCH
        3   r2  10.0.23.1     65003          r3      UNIQUE_MATCH
        4   r3  10.0.23.0     65002          r2      UNIQUE_MATCH
        5   r3  10.0.13.0     65009        None         HALF_OPEN
      hl: {"UNIQUE_MATCH": ok, "HALF_OPEN": bad, "65009": bad}
  - caption: "bgpSessionStatus goes one step further. r1 with r2 is ESTABLISHED; r1 with r3 is NOT_COMPATIBLE. r2 with r3 matched above, yet it is NOT_ESTABLISHED: the two can't reach each other, because FROM-R2 drops their BGP packets."
    run:
      cmd: bf.q.bgpSessionStatus().answer().frame()
      out: |2
          Node  Remote_IP Remote_Node Established_Status
        0   r1  10.0.12.1          r2        ESTABLISHED
        1   r1  10.0.13.1        None     NOT_COMPATIBLE
        2   r2  10.0.12.0          r1        ESTABLISHED
        3   r2  10.0.23.1          r3    NOT_ESTABLISHED
        4   r3  10.0.23.0          r2    NOT_ESTABLISHED
        5   r3  10.0.13.0        None     NOT_COMPATIBLE
      hl: {"ESTABLISHED": ok, "NOT_COMPATIBLE": bad, "NOT_ESTABLISHED": warn}
  - caption: "One session would come up, one is misconfigured, and one is blocked by a filter that has nothing to do with BGP's own lines. All three were found without starting a router."
```

```quiz
question: "Both routers' BGP lines point at each other correctly, but an access list between them blocks the session. What does bgpSessionStatus report?"
choices:
  - text: "NOT_ESTABLISHED: configured compatibly, but the peers cannot reach each other"
    correct: true
    why: "That is the status a configuration test can never find: both sides are right, and a filter elsewhere stops the session."
  - text: "NOT_COMPATIBLE"
    why: "That status means one or both peers are misconfigured; here both are configured right."
  - text: "HALF_OPEN"
    why: "HALF_OPEN is bgpSessionCompatibility's answer for a session with no compatible remote peer, which isn't the case here."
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

**What completeness costs.** An engineer is used to traceroute: one packet in, one path out. Here you
reason about large sets of packets, and Batfish's authors call that a mental shift. Even "these hosts
should reach those hosts" turns out to be vague. All of them, or some? With which ports?

A search of every flow also finds failures nobody cares about. Ask whether host A reaches service B, and the
answer may show packets that A sends with a false source address, which the access switch rightly drops. The
question was too wide, and a pile of such results can hide the real one.

The authors' remedies are narrower questions, sensible defaults and carefully chosen examples ([Brown et
al., 2023, §3, Lesson 4](https://foci.uw.edu/papers/sigcomm23-batfish-lessons.pdf)). So when a question
returns surprising failures, first ask whether you described the traffic you meant.

Each trace ends with a disposition, the flow's fate. The documentation's example traces end in values
such as `ACCEPTED` at the destination, `DENIED_IN` at an inbound access list named in the trace, and
`NO_ROUTE` where a router had nowhere to send the packet.

```show
title: "traceroute and reachability: one flow, or a whole set"
text: "Two questions about traffic, both answered from the computed forwarding tables, not from packets."
simplifies: "The questions' parameters are reduced to the ones in this section; the dispositions are the documentation's examples."
scene: {type: table}
tables:
  questions:
    columns: [question, you give it, it returns]
    rows:
      - [traceroute, one flow, "every path that flow takes"]
      - [reachability, "a set of flows, and which fate", "an example of each kind found"]
  dispositions:
    columns: [disposition, means]
    rows:
      - [ACCEPTED, delivered at the destination]
      - [DENIED_IN, dropped by an inbound filter]
      - [NO_ROUTE, a router had nowhere to send it]
simulate:
  - caption: "traceroute takes one flow you describe and follows it through every router's computed table, naming the route or filter that decided each hop."
    mark: {questions: {traceroute: info}}
  - caption: "Each path ends with a disposition, the flow's fate."
    mark: {dispositions: {ACCEPTED: ok, DENIED_IN: bad, NO_ROUTE: bad}}
  - caption: "reachability takes a whole set, such as any source in 10.0.0.0/8 to r3's loopback, and searches every flow in it for the kind you ask about."
    mark: {questions: {reachability: info}}
  - caption: "Ask it for failures. Zero rows back is the strong answer: no flow in the set can fail, for these configurations."
    mark: {questions: {reachability: ok}}
```

```quiz
question: "You ask reachability for every flow from 10.0.0.0/8 to r3's loopback that fails, and the answer has zero rows. What does that tell you?"
choices:
  - text: "That no flow in that set can fail, given these configurations: the search was exhaustive"
    correct: true
    why: "reachability considers every possible flow in the set you gave it. An empty answer is a guarantee, not a missing sample."
  - text: "Only that the few flows Batfish tried happened to succeed"
    why: "That is what a ping or traceroute gives you. reachability searches the whole space."
  - text: "That the question found nothing to test"
    why: "The set was given, any source in 10.0.0.0/8; zero rows means no failing flow exists in it."
```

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

Such a line can go unnoticed, because nothing is visibly broken: the filter loads and traffic flows. This
question gives you evidence that the line does nothing. Batfish's authors list that among its uses:
shrinking large access lists by removing entries that are redundant, no longer relevant or unreachable, and
testing the shorter list before it replaces the old one ([Brown et al., 2023,
§5.3](https://foci.uw.edu/papers/sigcomm23-batfish-lessons.pdf)).

But be careful before deleting the line in the example. The deny on line 20 was somebody's intention, so the
likelier repair is to move it above line 10.

```show
title: A line no packet reaches
text: "r3's access list FROM-LAN permits 10.1.0.0/16 on line 10 and denies 10.1.5.0/24 on line 20. Batfish tests two packets, then checks every line."
simplifies: "Cisco IOS writes the prefixes with wildcard masks: 0.0.255.255 is a /16 and 0.0.0.255 a /24. The answer tables are cut to the columns this card is about."
scene: {type: terminal, host: "python3: /root/bf", prompt: ">>>", from: "batfish/allinone 2026.8.27 (pybatfish 2026.8.27.3685), throwaway three-router snapshot (Dec 22 run)"}
simulate:
  - caption: "The snapshot holds r3 with the access list FROM-LAN."
    run:
      cmd: bf.init_snapshot("snapshot-acl", name="acl", overwrite=True)
      out: "'acl'"
  - caption: "h describes one packet: from 10.1.7.4 to r3's loopback. testFilters shows how FROM-LAN handles it: line 10 matches, and it is permitted, as intended."
    run:
      cmd: h = HeaderConstraints(srcIps="10.1.7.4", dstIps="10.255.0.3")
  - run:
      cmd: bf.q.testFilters(headers=h, nodes="r3", filters="FROM-LAN").answer().frame()
      out: |2
          Filter_Name  Action                           Line_Content
        0    FROM-LAN  PERMIT  10 permit ip 10.1.0.0 0.0.255.255 any
      hl: {"PERMIT": ok}
    caption: "Line 10 permits it."
  - caption: "A packet from 10.1.5.9 was meant to hit line 20's deny. But line 10 matches it first, and the first match wins, so it is permitted too."
    run:
      cmd: h = HeaderConstraints(srcIps="10.1.5.9", dstIps="10.255.0.3")
  - run:
      cmd: bf.q.testFilters(headers=h, nodes="r3", filters="FROM-LAN").answer().frame()
      out: |2
          Filter_Name  Action                           Line_Content
        0    FROM-LAN  PERMIT  10 permit ip 10.1.0.0 0.0.255.255 any
      hl: {"PERMIT": bad, "10 permit": warn}
    caption: "Permitted by line 10 as well."
  - caption: "filterLineReachability checks every packet at once: line 20 can never match, and line 10 is the line that blocks it (the reason it gives is BLOCKING_LINES). That is the review comment nobody made."
    run:
      cmd: bf.q.filterLineReachability().answer().frame()
      out: |2
                            Unreachable_Line                             Blocking_Lines
        0  20 deny ip 10.1.5.0 0.0.0.255 any  ['10 permit ip 10.1.0.0 0.0.255.255 any']
      hl: {"20 deny ip 10.1.5.0 0.0.0.255 any": bad, "10 permit ip 10.1.0.0 0.0.255.255 any": warn}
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

The authors tell a story from a real network that shows why this helps. An engineer was changing how the
network connected to its transit provider and expected to edit two border devices. Testing the planned
change with Batfish showed that routing policies on other devices interacted with it. After a few more
rounds, the correct change turned out to need edits on ten devices ([Brown et al., 2023,
§5.1](https://foci.uw.edu/papers/sigcomm23-batfish-lessons.pdf)). The engineer told the authors that Batfish
saved days of frustration and debugging, which is difficult to do on a live network.

Batfish can also break the network on purpose in its model. `fork_snapshot` copies a snapshot and
deactivates nodes or interfaces in the copy (its parameters are `deactivate_nodes` and
`deactivate_interfaces`), so "what if the r1 to r2 link fails?" is one more pair of snapshots to compare.

```show
title: The filter change, caught from the files
text: "Two snapshots of configuration, before and after r2's new outbound filter, compared by Batfish before anything is applied."
simplifies: "Small made-up Cisco IOS files. The question is narrowed to r3's loopback (dstIps); without that, its first example is r2's loopback, which the filter drops too. The question is built in a variable q to keep the line short."
scene: {type: terminal, host: "python3: /root/bf", prompt: ">>>", from: "batfish/allinone 2026.8.27 (pybatfish 2026.8.27.3685), throwaway three-router snapshots (Dec 22 run)"}
simulate:
  - caption: "The pipeline uploads the network as it is now."
    run:
      cmd: bf.init_snapshot("snapshot-before", name="before", overwrite=True)
      out: "'before'"
  - caption: "Then as the change would leave it: in after, r2's outbound route map TO-R1 allows only the prefix list CUSTOMER, 10.20.0.0/24."
    run:
      cmd: bf.init_snapshot("snapshot-after", name="after", overwrite=True)
      out: "'after'"
  - caption: "differentialReachability searches for flows whose fate differs between the two. Here it looks only at traffic to r3's loopback."
    run:
      cmd: q = bf.q.differentialReachability(headers=HeaderConstraints(dstIps="10.255.0.3"))
  - run:
      cmd: d = q.answer(snapshot="after", reference_snapshot="before").frame()
    caption: "The answer is a table with one row per flow it found."
  - run:
      cmd: print(d.Flow[0])
      out: start=r1 [10.0.12.0->10.255.0.3 ICMP (type=8, code=0)]
      hl: {"10.255.0.3": info}
    caption: "One row: a ping from r1 to r3's loopback, 10.255.0.3."
  - run:
      cmd: print(d.Snapshot_Traces[0])
      out: "[((ORIGINATED(default), NO_ROUTE(Discarded)))]"
      hl: {"NO_ROUTE": bad}
    caption: "In after, r1 has no route for it and drops it. In before, its one trace went through r2 and ended ACCEPTED at r3's loopback. A test on this answer fails, and the gate stops the change before any router is touched."
```

```quiz
question: "You want to know, before the change, what happens if the r1 to r2 link fails after it. How do you ask Batfish?"
choices:
  - text: "fork_snapshot the after snapshot with that link's interfaces deactivated, then compare the fork with a differential question"
    correct: true
    why: "fork_snapshot copies a snapshot and deactivates nodes or interfaces in the copy; the failure becomes one more pair of snapshots."
  - text: "Shut the link in the lab and run the questions again"
    why: "Batfish needs no running network: the failure is made in its model, from the files."
  - text: "Ask compareFilters about the link"
    why: "compareFilters compares two versions of a filter line by line; it doesn't model a failed link."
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

A gate before each change is not the only way to use it. Batfish's authors also see teams run it
regularly on the configurations collected from the live routers. That can't stop a mistake from reaching
the network, but it needs no pipeline, and it catches changes that went around the pipeline. They found
it used even by organizations that do have a gate ([Brown et al., 2023,
§5.2](https://foci.uw.edu/papers/sigcomm23-batfish-lessons.pdf)). It is the same idea as running this
module's intent suite on a schedule.

```show
title: "Each assert helper is one question"
text: "What the pybatfish helpers in the sketch run, and when each one raises."
simplifies: "Three of the helpers; their optional filters (nodes, status) are left out."
scene:
  type: tree
  layout: outline
  from: "pybatfish/client/asserts.py on GitHub (master, read Dec 23 2026)"
  nodes:
    - {id: f1, label: "test_no_undefined_…"}
    - {id: a1, label: "assert_no_undefined_…", parent: f1}
    - {id: q1, label: "undefinedReferences", parent: a1}
    - {id: f2, label: "test_every_bgp_session…"}
    - {id: a2, label: "assert_no_incompatible_…", parent: f2}
    - {id: q2, label: "bgpSessionCompatibility", parent: a2}
    - {id: a3, label: "assert_no_unestablished…", parent: f2}
    - {id: q3, label: "bgpSessionStatus", parent: a3}
simulate:
  - caption: "The first helper runs undefinedReferences with no filters. Any row in the answer means a name is used and never defined, and the helper raises."
    mark: {q1: {text: "rows → raise", tone: warn}}
  - caption: "The second runs bgpSessionCompatibility, ignores the rows that are fine (UNIQUE_MATCH, DYNAMIC_MATCH, UNKNOWN_REMOTE), and raises on any left."
    mark: {q2: {text: "rows → raise", tone: warn}}
  - caption: "The third runs bgpSessionStatus and asks only for NOT_ESTABLISHED: sessions configured right that still won't come up."
    mark: {q3: {text: NOT_ESTABLISHED, tone: warn}}
  - caption: "A helper that raises makes its pytest test fail, so a pipeline stage running this file goes red on a bad change."
    mark: {f1: {text: PASSED or FAILED, tone: info}, f2: {text: PASSED or FAILED, tone: info}}
```

```quiz
question: "A reachability question searches every TCP flow from 10.1.0.0/16 to r3's server on port 443 for ones that fail, and returns zero rows. What does that tell you?"
choices:
  - text: "That, as configured, no flow in that set fails: the search considered every one of them"
    correct: true
    why: "Reachability is an exhaustive search over the flows you describe, so an empty answer for failures is a guarantee about the modeled network, not a sample."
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

How far can the model be trusted? You might expect trouble mainly from bugs in router software and from
differences between versions. The authors report that they rarely met problems of that kind. Most of the
gaps came from undocumented behavior: configurations that stray from the usual pattern, where the vendor
doesn't say what the router will do.

Their cure is instructive. They build small labs with the vendors' real software, collect the routes and
ping results, and check every day that the model gives the same answers. In other words, the tool that
saves you from running a twin is itself tested against twins. They are plain that this doesn't guarantee
a perfect match, and add that a model can be useful without one, since even one with bugs can find
serious errors ([Brown et al., 2023, §3 and
§4.3](https://foci.uw.edu/papers/sigcomm23-batfish-lessons.pdf)).

| | Configuration analysis (Batfish) | Twin | Checks on the real network |
|---|---|---|---|
| needs | the configuration files | a copy of the network running | the network |
| tests the real software | no, a model of it | yes | yes |
| packets covered | every flow in the question | the ones you send | the ones you send |
| finds drift on the real routers | only if given their live configurations | no | yes |
| when in the pipeline | before the twin | before the change | before and after the change |

So it adds a layer, it doesn't replace one. A team that has it runs it right after the unit tests; the
twin and the real network's own checks stay.

```show
title: "Four kinds of trouble, three ways to test"
text: "Which layer catches which mistake, from the table above."
simplifies: "Four rows of the comparison; it assumes the twin runs the same software as the real routers."
scene:
  type: lanes
  lanes: [{bf: Batfish}, {twin: twin}, {real: real network}]
  slots: [{bug: software bug}, {flow: an unsent packet}, {drift: drift}, {hw: hardware}]
simulate:
  - caption: "The router's software treats a setting differently from Batfish's model. Only something running the real software sees it."
    pins: {now: bug}
    mark: {bf.bug: {text: misses, tone: bad}, twin.bug: {text: catches, tone: ok}, real.bug: {text: catches, tone: ok}}
  - caption: "A packet nobody thought to send fails. Batfish's search considered it; the twin and the real network only test what is sent."
    pins: {now: flow}
    mark: {bf.flow: {text: catches, tone: ok}, twin.flow: {text: misses, tone: bad}, real.flow: {text: misses, tone: bad}}
  - caption: "A router was changed by hand. The real network's checks see it; Batfish only if it is given the live configurations; the twin, built from the design, doesn't."
    pins: {now: drift}
    mark: {bf.drift: {text: only with live configs, tone: warn}, twin.drift: {text: misses, tone: bad}, real.drift: {text: catches, tone: ok}}
  - caption: "A failing optic or a full queue exists only on the real network. Each layer covers a gap another leaves."
    pins: {now: hw}
    mark: {bf.hw: {text: misses, tone: bad}, twin.hw: {text: misses, tone: bad}, real.hw: {text: catches, tone: ok}}
```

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

Three reasons, stated so you can judge them for your own network:

- **Memory.** Batfish's own requirements start at 8 GB of memory for its example notebooks, while each lab in
  this module is kept under about 2.5 GiB for the whole lab, routers included.
- **Fetching.** Its image would be fetched from the internet, and PYITE's labs run with nothing fetched at lab
  time unless it is pinned into an image when PYITE is built; adding it is a separate decision.
- **Scope.** The module's labs teach the tests that need no extra service (pytest, Nornir, the source of truth
  and a twin), which every network can use.

Configuration analysis is the next layer up, and this lesson is how you'd recognize when you need it: many
devices, many filters, and changes whose effect on "every packet" matters more than on the few you can test
by hand.

```show
title: "Batfish against this module's lab budget"
text: "The three reasons in this section, as numbers and rules you can check."
simplifies: "Batfish's smallest published requirement against the module's limit for a whole lab."
scene: {type: table, from: "Batfish README system requirements; labs/auto-network-testing/check/series.yaml budget"}
tables:
  fit:
    columns: [what, Batfish needs, a lab here has]
    rows:
      - [memory, "8 GB (example notebooks)", "2.5 GiB budget, routers included"]
      - [image, "batfish/allinone, fetched", "only images pinned at build"]
      - [what it teaches, configuration analysis, "pytest, Nornir, SoT, a twin"]
simulate:
  - caption: "Memory: Batfish's smallest published requirement is 8 GB, for its example notebooks; 32 GB for production networks. A whole lab here has a 2.5 GiB budget."
    mark: {fit: {memory: bad}}
  - caption: "Fetching: its image comes from the internet, and PYITE's labs fetch nothing at lab time. Pinning it into an image would be a separate decision."
    mark: {fit: {image: warn}}
  - caption: "Scope: the module teaches the tests every network can run without an extra service. This lesson is how you'd know when analysis is worth adding."
    mark: {fit: {what it teaches: ok}}
```

```quiz
question: "Why do this module's labs read about Batfish instead of running it?"
choices:
  - text: "Its requirements start at 8 GB of memory, its image would have to be pinned into PYITE at build time, and the module teaches the tests every network can use first"
    correct: true
    why: "Three reasons stated so you can weigh them for your own network; configuration analysis is the next layer up."
  - text: "Batfish can't read FRR configurations"
    why: "FRR is on the README's list of fully supported platforms."
  - text: "Batfish needs a paid license for lab use"
    why: "Batfish and pybatfish are released under the Apache License 2.0."
```

## Summary

- Configuration analysis reads the configuration files, models what each router would do with them and computes
  what the whole network would do. No router runs.
- Batfish works in four steps: parse each file, build a vendor-independent model of each device, compute the
  data plane, and answer questions from the result.
- A line Batfish could not parse is missing from its model. So the first questions, every time, are whether
  each file parsed and which lines raised warnings.
- Some mistakes show in the text alone, such as a route map that uses a prefix list nobody defined.
- The two questions about sessions differ: compatibility compares the two sides' lines, and status says whether the
  session would come up, which a filter elsewhere can prevent.
- Reachability searches every flow you describe. An empty answer for failing flows is a guarantee for the
  configurations as modeled, which a ping can't give.
- A differential question compares the network before and after a planned change, so a lost route is found
  before any router is touched.
- Batfish models router software and a twin runs it, so each catches what the other misses. Neither can prove
  anything about hardware, load or timing.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Configuration analysis | finding errors by reasoning about configuration files, without running the devices | Concepts for this lesson |
| Snapshot (Batfish) | a folder of configuration files that describes the network at one moment, or as a change would leave it | A snapshot and a session |
| Model | Batfish's own description of each device, in one vendor-independent form | How Batfish works |
| Data plane | the routing and forwarding tables that the configured protocols produce | How Batfish works |
| Flow | a description of packets by their header fields: addresses, protocol and ports | Concepts for this lesson |
| Question | one kind of analysis run on a snapshot; each answer is a table | Concepts for this lesson |
| Undefined reference | a name that is used in a configuration but never defined | Questions about the configuration itself |
| Session compatibility | whether each configured session's two sides point at each other | Questions about sessions |
| Reachability | an exhaustive search of a set of flows for ones that succeed or fail | Questions about traffic: every packet, not one |
| Disposition | a flow's fate at the end of its trace, such as accepted or denied | Questions about traffic: every packet, not one |
| Shadowed line | a filter line no packet can reach, because an earlier line already matches | Questions about filters |
| Differential question | a question that compares two snapshots and answers with the differences | Before and after: differential questions |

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

   The twin runs the real software, so it catches behavior the model gets wrong or lines that didn't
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

- [pybatfish: asserts.py](https://github.com/batfish/pybatfish/blob/master/pybatfish/client/asserts.py): "Utility assert functions for writing network tests (or policies)"; the question each helper runs and the rows that make it raise (Batfish answers in pytest).

- [Batfish project site](https://batfish.org/): "An open source network configuration analysis tool" that "finds errors and guarantees the correctness of planned or current network configurations"; tutorials on ACLs, forwarding, failures and routing; the publications list (Introduction, how Batfish works).
- [Batfish on GitHub, README](https://github.com/batfish/batfish): "complete models of network behavior from device configurations"; "does NOT require direct access to network devices"; extra data (external BGP routes, LLDP or CDP topology); supported platforms including FRR, Cumulus, SONiC, Juniper, Arista, Cisco, Nokia, Palo Alto Networks; the `batfish/allinone` image; system requirements (8 GB for the example notebooks, 32 GB for production networks); the Apache License 2.0; the repository's languages, mostly Java (how Batfish works, why the labs don't run it).
- [pybatfish on GitHub](https://github.com/batfish/pybatfish): the Python client, Apache-2.0; [`pybatfish/client/asserts.py`](https://github.com/batfish/pybatfish/blob/master/pybatfish/client/asserts.py): "Utility assert functions for writing network tests", each raising on failure, and the names quoted; [`session.py`](https://github.com/batfish/pybatfish/blob/master/pybatfish/client/session.py): `fork_snapshot` with `deactivate_nodes` and `deactivate_interfaces` (Batfish answers in pytest, differential questions).
- Fogel et al. (University of California, Los Angeles; University of Southern California; Microsoft Research), [A General Approach to Network Configuration Analysis](https://www.usenix.org/conference/nsdi15/technical-sessions/presentation/fogel), USENIX NSDI 2015 ([paper](https://files.usenix.org/s3fs-public/cdn/nsdi15-paper-fogel.pdf)): "faithfully deriving and then analyzing the data plane"; §1: configuration errors are common, the Time Warner nation-wide outage of over an hour (the paper's reference 3), configuration-file analysis that models single aspects, data-plane snapshot analysis that cannot act before bad forwarding, backup paths that fail only after a failure, two university campus networks with most errors confirmed and several fixed within a day (Introduction, how Batfish works).
- Matt Brown, Ari Fogel, Daniel Halperin, Victor Heorhiadi, Ratul Mahajan and Todd Millstein, [Lessons from the evolution of the Batfish configuration analysis tool](https://foci.uw.edu/papers/sigcomm23-batfish-lessons.pdf), ACM SIGCOMM 2023 ([DOI](https://doi.org/10.1145/3603269.3604866)): §2 the original design; §3 the five lessons (Datalog, binary decision diagrams, fidelity, usability, other uses); §4.1 sessions re-evaluated during data plane generation; §4.3 validation against real device software; §5 how engineers use it (Introduction, how Batfish works, and each question's section).
- Nick Feamster and Hari Balakrishnan, [Detecting BGP Configuration Faults with Static Analysis](https://www.usenix.org/conference/nsdi-05/detecting-bgp-configuration-faults-static-analysis), USENIX NSDI 2005: configuration analysis before Batfish; "only the parser must be modified" (Introduction, how Batfish works).
- Peyman Kazemian, George Varghese and Nick McKeown, [Header Space Analysis: Static Checking for Networks](https://www.usenix.org/conference/nsdi12/technical-sessions/presentation/kazemian), USENIX NSDI 2012: packets as points in the space of all headers (Introduction).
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
