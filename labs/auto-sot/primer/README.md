# Intended state, actual state, and one place to keep the truth

## Introduction

**What a source of truth is, and the problem it solves.** Ask three people in a network team where router r2's loopback address is written down, and you may get
three answers: a spreadsheet, a wiki page, and "on the router, just log in". Each of them was right once.
When they disagree, nobody knows which one to believe, and a script that reads the wrong one configures
the wrong thing on forty routers at once.

A **source of truth** is the answer to that question: one agreed place that says how the network should
be. This module uses NetBox, an open-source application built for exactly that job. You describe the
network in it (sites, devices, interfaces, cables, addresses), and your automation reads from it instead of
from a spreadsheet or from the routers themselves. This reading lesson has nothing to run; the labs that
follow put NetBox in your lab, offline, next to the routers it describes.

**Where it came from.** Jeremy Stretch, a network engineer at the company DigitalOcean, built NetBox in 2015 as part of
an effort to automate the company's network provisioning. DigitalOcean released it as open source in June
2016 (NetBox documentation, Introduction). The section "Intended state and actual state" below
shows what that origin meant for NetBox's design, with a card that steps through it.

**What operators asked for in 2002.** The two states were a sore point for network engineers long before
NetBox. The report of a 2002 workshop of the Internet Architecture Board, whose story `py-net-netconf`
tells, lists what the operators said they needed ([RFC 3535 §3](https://www.rfc-editor.org/rfc/rfc3535.html#section-3)):

- The second item is that "it is necessary to make a clear distinction between configuration data, data that
  describes operational state and statistics". The reason given is a practical one: some devices "make it
  very hard to determine which parameters were administratively configured" and which were learned some other
  way.
- The ninth describes what this module builds: network-wide configurations "are typically stored in central
  master databases and transformed into formats that can be pushed to devices".

**Where it's used today.** NetBox's documentation says that thousands of organizations around the world
use it as their central network source of truth, and that the open-source project is now stewarded by
the company NetBox Labs with a team of volunteer maintainers (NetBox documentation, Introduction). Tools
reach it through its API. The netbox.netbox collection for Ansible, the one this module uses, has modules
that define the intended state in NetBox and plugins that drive automation from NetBox's data
([netbox.netbox collection](https://github.com/netbox-community/ansible_modules)). NetBox's design also
has descendants: Nautobot, another open-source source of truth, began as a fork of NetBox version 2.10.4
([Nautobot README](https://github.com/nautobot/nautobot)).

**Where this lesson fits.** This is the first lesson of the module "NetBox as the source of truth", in
the Automation area, and it comes after the Ansible module that starts with `ans-primer`. It lays out the
ideas and has nothing to run. `sot-reading-ipam` then goes deep into addresses, and five labs build one
NetBox-driven network step by step: `sot-nb-model`, `sot-nb-load`, `sot-nb-inventory`, `sot-nb-ipam` and
`sot-nb-reconcile`. `sot-troubleshooting` closes the module with tickets. The map in the next section shows
the order.

## Before you start

This module builds on two earlier ones, and doesn't teach them again:

- `ans-primer`: Ansible's inventory, playbooks, modules and collections. Every lab here runs Ansible.
- `py-net-api`: calling an HTTP API from Python with a token, reading status codes and JSON answers.
  NetBox is an HTTP API first.

Good background, not required: `auto-iac-roles`, where one YAML file, `fabric.yml`, already plays the part
of a source of truth for three routers. This module replaces that file with a real tool.

The examples also assume the basics of a routed network: what an interface, a loopback address and a Virtual
LAN (VLAN) are, and how to read an IPv4 prefix such as a /31 or a /32. The Git idea used near the end is a
diff that someone reviews before it is merged.

## The big picture

The card below plays out the question the Introduction opened with, and the map after it shows the order
of this module's lessons.

```show
title: "Three places that once were right"
text: "Where r2's loopback is written down, who keeps each place current, and what a script gets when it reads one."
simplifies: "Three old places and one new one; real teams have more."
scene:
  type: lanes
  lanes: [{sheet: spreadsheet}, {wiki: wiki page}, {rtr: the router}, {nb: NetBox}]
  slots: [{who: who updates it}, {script: a script reads it}]
simulate:
  - caption: "Each place was right on the day someone last edited it. Nobody's job is to keep the spreadsheet and the wiki in step."
    pins: {now: who}
    mark: {sheet.who: {text: whoever remembers, tone: warn}, wiki.who: {text: whoever remembers, tone: warn}, rtr.who: {text: whoever typed last, tone: warn}}
  - caption: "A script that reads the router learns what is, not what should be: a hand change at 3 a.m. becomes the plan."
    pins: {now: script}
    mark: {rtr.script: {text: "what is, not intended", tone: bad}, sheet.script: {text: maybe stale, tone: warn}, wiki.script: {text: maybe stale, tone: warn}}
  - caption: "A source of truth is one agreed place for how the network should be. Changes start there, and automation reads from there."
    mark: {nb.who: {text: every change starts here, tone: ok}, nb.script: {text: the intended state, tone: ok}}
```

```mermaid
flowchart TD
  P["sot-primer<br/>(this lesson)"] --> I["sot-reading-ipam<br/>prefixes, next free address"]
  I --> M["sot-nb-model<br/>enter the network by hand and by API"]
  M --> L["sot-nb-load<br/>load the design from YAML, twice"]
  L --> V["sot-nb-inventory<br/>NetBox as Ansible's inventory"]
  V --> A["sot-nb-ipam<br/>a new link, addressed from NetBox"]
  A --> R["sot-nb-reconcile<br/>find the drift, fix the right side"]
  R --> T["sot-troubleshooting<br/>tickets"]
```

## Concepts for this lesson

- **Intended state.** How the network should be: the plan that people agreed. NetBox's documentation
  calls it the *desired state*.
- **Actual state.** How the network is right now, as the routers report it. Also called the
  *operational state*.
- **Drift.** A difference between the two: a setting on a router that the plan doesn't have, or a
  setting in the plan that the router doesn't have.
- **Source of truth.** A store of data that everyone agrees is correct for a clearly defined area,
  such as "all IP prefixes".
- **Object.** One thing NetBox records: a site, a device, an interface, an address. Each object has an
  `id`, a number NetBox gives it, and fields such as `name` or `status`.
- **Slug.** A short, web-address-safe form of a name, used to refer to an object: the site "Lab A"
  might have the slug `lab-a`.
- **API token.** A long secret string a program sends with each request instead of a password, so
  NetBox knows who is asking and what they may do.
- **Dynamic inventory.** An Ansible inventory that is asked for, from another system, each time a
  playbook runs, instead of being written in a file.

## Intended state and actual state

A building has architect's drawings, and it has the building. Usually they agree. When a contractor
moves a wall without telling anyone, the drawings are now wrong, and the next contractor who drills
where the drawings say there is no pipe hits a pipe. The drawings are the intended state; the building is
the actual state; the moved wall is drift.

A network is the same. The intended state is the design: r1 has loopback 10.255.0.1/32, its eth1 faces r2,
the link between them is 10.0.12.0/31. The actual state is what the routers say when you ask them. Every
change should start in the intended state and then be pushed to the routers, so the two agree again.
Drift appears when that order is broken: someone fixes an outage at 3 a.m. by typing on the router, and the
fix never makes it into the design.

NetBox was written for that order of work. It began as part of one company's effort to automate its network
provisioning: programs, not people, would set up new parts of the network, from a record of what they
should be.

A tool that builds the network from a record needs a record it can trust. So NetBox takes a clear
position. Its documentation says that NetBox "intends to represent the desired state of a network versus
its operational state". **The decision that follows: automated import of live network state is strongly
discouraged, and every piece of data should be vetted by a person before it goes in.** It is the
drawings, not a survey of the building. That choice shapes everything else in this module: NetBox tells
your automation what *should* be configured, and a separate step compares that with what *is*
configured.

Network operators asked for a clear line between the two states long before NetBox; the Introduction has
the story.

```show
title: Why NetBox holds the design, not the network
text: "Where NetBox came from, and the rule its documentation draws from that (NetBox documentation: Introduction)."
simplifies: "Four lines of the NetBox documentation's history and design philosophy; NetBox's later stewardship by NetBox Labs is left out."
stage:
  nodes:
    stretch: {at: [40, 40], icon: "👤", label: Jeremy Stretch}
    do: {at: [40, 260], icon: "🏢", label: DigitalOcean}
    netbox: {at: [260, 150], kind: server, label: NetBox}
    eng: {at: [260, 360], icon: "👤", label: a person}
    auto: {at: [480, 40], kind: server, label: automation}
    net: {at: [480, 260], kind: router, label: the network}
  links:
    - stretch-netbox
    - do-netbox
    - eng-netbox
    - netbox-auto
    - auto-net
    - net-netbox
tables:
  "NetBox":
    columns: [point, what the documentation says]
    rows: []
simulate:
  - caption: "2015: Jeremy Stretch builds NetBox at DigitalOcean, to automate the company's network provisioning."
    send: [{from: stretch, to: netbox, label: builds it}]
    tables: {"NetBox": {set: [["2015", built to automate provisioning]]}}
  - caption: "June 2016: DigitalOcean releases it as open source."
    send: [{from: do, to: netbox, label: open source}]
    ports: {netbox:do: {text: open source, tone: info}}
    tables: {"NetBox": {set: [[June 2016, open source]]}}
  - caption: "Its design: NetBox represents the desired state of a network, not its operational state. Automation reads that design and sets up the network from it."
    send:
      - {from: netbox, to: auto, label: desired state}
      - {from: auto, to: net, label: provision, at: 0.8}
    ports: {netbox:auto: {text: desired state, tone: ok}}
    tables: {"NetBox": {set: [[holds, desired state]]}}
  - caption: "So importing live network state automatically is strongly discouraged; a person vets data first. A separate check compares the design with the routers."
    send:
      - {from: net, to: netbox, label: live import, color: "#c92a2a", drop: discouraged}
      - {from: eng, to: netbox, label: vetted data, at: 0.8, color: "#2b8a3e"}
    ports: {netbox:eng: {text: vetted by a person, tone: ok}}
    tables: {"NetBox": {set: [[live import, strongly discouraged]]}}
```

```show
title: How drift happens
text: A design, a router, and an urgent change typed straight onto the router.
simplifies: One router and one setting; how the setting got onto the router the first time (the labs' playbooks) is one arrow.
stage:
  nodes:
    nb: {at: [80, 140], icon: "📘", label: NetBox (intended)}
    auto: {at: [320, 140], icon: "⚙", label: automation}
    r1: {at: [560, 140], kind: router, label: r1 (actual)}
    eng: {at: [560, 20], icon: "👤", label: engineer at 3 a.m.}
  links: [nb-auto, auto-r1, eng-r1]
tables:
  "r1 eth1 address":
    columns: [where, value]
    rows:
      - [NetBox, 10.0.12.0/31]
      - [r1, "(not set)"]
simulate:
  - caption: Automation reads the intended address from NetBox.
    send: [{from: nb, to: auto, label: "10.0.12.0/31", color: "#1c7ed6"}]
  - caption: It configures r1 to match. The two states agree.
    send: [{from: auto, to: r1, label: "set address", color: "#2b8a3e"}]
    tables: {"r1 eth1 address": {set: [[r1, 10.0.12.0/31]]}}
  - caption: During an outage an engineer changes the address by hand on r1. The fix works, and nobody updates NetBox.
    send: [{from: eng, to: r1, label: "typed by hand", color: "#e8590c"}]
    tables: {"r1 eth1 address": {set: [[r1, "10.0.12.4/31 (drift)"]]}}
  - caption: "NetBox and r1 now disagree. The next automation run will put the old address back, or a script that trusts r1 will spread the hand-typed one. Either way, someone has to decide which is right."
    ports: {r1:auto: {text: drift, tone: bad}}
```

```quiz
question: "A script reads every router's running configuration each night and writes it into NetBox as the new truth. What does that make NetBox?"
choices:
  - text: "A record of the actual state, so it can no longer tell anyone what the network should be"
    correct: true
    why: "Copying the live network in makes every hand-typed mistake part of the plan. NetBox's documentation strongly discourages automated import of live network state for this reason."
  - text: "A better source of truth, because it is always up to date"
    why: "It is up to date with what is, not with what should be: a wrong setting on a router becomes the plan the next morning."
  - text: "Nothing changes: NetBox ignores data it didn't create"
    why: "NetBox stores whatever it is given; it has no way to tell a vetted design from a copied mistake."
```

## Why one source of truth

NetBox's own planning guide defines the term plainly: a source of truth is "any repository of data that
is authoritative for a given domain". A spreadsheet of prefixes can be one. The guide gives two
conditions, and both matter:

1. Everyone involved agrees that this data is correct.
2. The area it covers (its *domain*) is well defined: "all IP prefixes", "every cable in building A".

Break the first condition and you get the failure the guide calls *multiple conflicting sources*:
two copies of the spreadsheet, each edited by a different team. Break the second and two tools hold
the same kind of data with no rule for which wins. The guide's worst case is *no source of truth at all*:
"operators may be just using any (presumed) available IP from a subnet without ever recording its usage".

Automation makes this sharper. A person who finds two spreadsheets that disagree stops and asks. A
playbook doesn't stop; it reads whichever file it was pointed at, at full speed. So an automated network
needs its intended state in one place that programs can read, with a clear owner for each area. NetBox's
guide adds that the domains can be split between tools (some teams keep only addresses in NetBox) "so
long as everyone involved agrees which tool is authoritative for each domain".

The guide also warns: "Your source of truth is only as good as the data it holds." NetBox can check that a
cable joins two interfaces that exist; it cannot know whether the cable *should* be there. That
judgment stays with people, which is why the guide asks that data be checked by a human before it goes in.

```show
title: Two spreadsheets, one address
text: Two teams each keep a list of the 10.0.12.0/24 link addresses. Each list is right about its own team's work.
simplifies: Two teams and one prefix; how each team shares its spreadsheet is left out.
stage:
  nodes:
    a: {at: [60, 60], icon: "📄", label: team A's sheet}
    b: {at: [60, 230], icon: "📄", label: team B's sheet}
    r1: {at: [420, 60], kind: router}
    r5: {at: [420, 230], kind: router}
    nb: {at: [700, 145], icon: "📘", label: NetBox}
  links: [a-r1, b-r5, nb-r1, nb-r5]
tables:
  "who uses 10.0.12.0/31":
    columns: [list, says]
    rows: []
simulate:
  - caption: Team A gives the r1 to r2 link 10.0.12.0/31 and writes it in its sheet.
    send: [{from: a, to: r1, label: "10.0.12.0/31", color: "#e8590c"}]
    tables: {"who uses 10.0.12.0/31": {set: [["team A", "r1 to r2"]]}}
  - caption: Team B's sheet has never heard of it. Its first free row is also 10.0.12.0/31, so the new r5 to r6 link gets it too.
    send: [{from: b, to: r5, label: "10.0.12.0/31", color: "#e8590c"}]
    tables: {"who uses 10.0.12.0/31": {set: [["team B", "r5 to r6"]]}}
  - caption: "Both links come up and the same prefix is now in two places. Routing to it breaks in ways that depend on where you stand. Neither sheet was wrong by its own rules."
    ports: {r1:a: {text: duplicate, tone: bad}, r5:b: {text: duplicate, tone: bad}}
  - caption: With one agreed record, the second team asks NetBox for a free prefix and NetBox answers with one that nobody has. sot-reading-ipam shows how that answer is made.
    send: [{from: nb, to: r5, label: "10.0.12.2/31", color: "#2b8a3e"}]
    ports: {r1:a: null, r5:b: null}
    tables: {"who uses 10.0.12.0/31": {set: [["NetBox", "r1 to r2 only"]]}}
```

```quiz
question: "The server team keeps its addresses in a DHCP tool, the network team keeps prefixes in NetBox, and everyone agrees which tool owns which. Is that a source of truth?"
choices:
  - text: "Yes: each domain has one agreed, authoritative store, which is what the definition asks"
    correct: true
    why: "NetBox's planning guide calls this an entirely valid approach so long as everyone agrees which tool is authoritative for each domain."
  - text: "No: there must be exactly one tool for everything"
    why: "The definition is per domain. One store per domain, clearly agreed, is the requirement, not one tool overall."
  - text: "Only if the two tools hold the same data"
    why: "Two tools holding the same data is the conflicting-sources problem, the very thing a source of truth avoids."
```

## What NetBox is, and what it is not

NetBox is a web application, written in Python, that keeps its data in a PostgreSQL database (its
installation guide lists Python, PostgreSQL and Redis as what it needs) and shows the data in a web
interface and an API. Its documentation says it "was built specifically to serve the
needs of network engineers and operators". It covers two large areas, and their names come back
everywhere in it:

- **Data Center Infrastructure Management (DCIM):** the physical side. Sites, racks, devices, their
  interfaces, and the cables between them. API paths for these start with `/api/dcim/`.
- **IP Address Management (IPAM):** the addressing side. Prefixes, IP addresses, Virtual Routing and
  Forwarding (VRF) instances and Virtual LANs (VLANs). Paths start with `/api/ipam/`.

Just as important is what it does not do. The documentation lists functions outside its scope: network
monitoring, a DNS server, a RADIUS server, configuration management and facilities management. NetBox
never logs in to a router. It does not push configuration, and it does not watch the network. In the
documentation's words, it "can be used to great effect in populating external tools with the data they
need". In this module that external tool is Ansible: NetBox says what should be, Ansible makes it so, and
a script of yours checks the result.

```show
title: "What NetBox does, and who does the rest"
text: "NetBox's two areas, the functions its documentation puts out of scope, and who does them in this module."
simplifies: "Five of the out-of-scope functions the documentation lists; RADIUS and facilities management have no part in these labs."
scene: {type: table}
tables:
  scope:
    columns: [function, "NetBox?", in this module]
    rows:
      - ["DCIM: devices, cables", "yes: /api/dcim/", sot-nb-model]
      - ["IPAM: prefixes, addresses", "yes: /api/ipam/", sot-nb-ipam]
      - [configuration management, "no", Ansible]
      - [network monitoring, "no", drift.py checks the result]
      - [DNS server, "no", "ns1 (auto-iac, auto-opentofu)"]
simulate:
  - caption: "The physical side: sites, devices, interfaces and the cables between them, under /api/dcim/."
    mark: {scope: {"DCIM: devices, cables": ok}}
  - caption: "The addressing side: prefixes, addresses, VRFs and VLANs, under /api/ipam/."
    mark: {scope: {"IPAM: prefixes, addresses": ok}}
  - caption: "NetBox never logs in to a router and never pushes a line. Ansible reads NetBox and makes the routers match."
    mark: {scope: {configuration management: info}}
  - caption: "Nor does it watch the network: a script compares the routers with NetBox. A DNS server is another program again."
    mark: {scope: {network monitoring: info, DNS server: muted}}
```

<details class="deeper"><summary>Going deeper: NetBox's design rules</summary>

NetBox's introduction names three design ideas. *Replicate the real world*: the data model is built to
"accurately reflect a real-world network", which is why a cable joins two interfaces rather than two
devices. *Serve as a source of truth*: the desired-state rule above. *Keep it simple*: "When given a
choice between a relatively simple 80% solution and a much more complex complete solution, the former
will typically be favored." Where the model stops, NetBox has custom fields (an extra field on an existing
kind of object) and plugins (new kinds of object).

</details>

```quiz
question: "A teammate enters a new VLAN in NetBox and expects the switches to have it a minute later. What is wrong with that expectation?"
choices:
  - text: "NetBox never logs in to a device or pushes configuration; another tool, Ansible in this module, reads NetBox and makes the devices match"
    correct: true
    why: "Configuration management is on the documentation's list of functions outside NetBox's scope. NetBox says what should be; Ansible makes it so."
  - text: "Nothing: VLANs are part of IPAM, and IPAM pushes them to the switches"
    why: "IP Address Management (IPAM) is the addressing side of NetBox's data: prefixes, addresses, VRFs and VLANs. It records them; it does not configure anything."
  - text: "NetBox pushes it, but only after its network monitoring confirms the switch is up"
    why: "Network monitoring is also outside NetBox's scope. NetBox does not watch the network; in this module a script checks the result."
```

## What NetBox models: one router, object by object

NetBox doesn't store "a router" as one record. It stores a set of linked objects, and each answers one
question. Here they are for one example router, r1, in a lab with two routers (values made up for this
lesson; the labs use their own design):

| Object | The question it answers | r1's example |
|---|---|---|
| **Site** | Where is it? Usually a building or campus. | site `Lab A`, slug `lab-a` |
| **Manufacturer** | Who makes the hardware or software? | `FRRouting` |
| **Device type** | Which make and model, with which ports? | `frr-router`, with interfaces `eth1`, `eth2` |
| **Device role** | What job does it do in the network? | `core-router` |
| **Platform** | Which operating system runs on it? | `frr` |
| **Device** | This one box. | `r1`: role core-router, type frr-router, site Lab A, status active |
| **Interface** | One port on the device. | `r1 eth1`, `r1 lo` |
| **Cable** | Which port is plugged into which? | `r1 eth1` to `r2 eth1` |
| **VLAN** | Which layer 2 domain, by number and name? | VLAN 10 `users` |
| **Prefix** | Which subnet is planned, and for what? | `10.0.12.0/31` |
| **IP address** | Which address is on which interface? | `10.0.12.0/31` on `r1 eth1` |

<details class="deeper"><summary>Going deeper: where the word slug comes from</summary>

NetBox is built on Django, a Python web framework (NetBox documentation, Introduction), and
Django's documentation says where the word comes from: "Slug is a newspaper term"
([Django documentation: SlugField](https://docs.djangoproject.com/en/5.2/ref/models/fields/#slugfield)).

</details>

A few of these deserve a closer look, because the labs lean on them.

**Device type and device.** A device type is the catalog page: NetBox's documentation describes it as
"a particular make and model of hardware that exists in the real world", including its list of interfaces.
A device is one box of that type. When you create a device, NetBox copies the type's interfaces onto it:
the documentation says each device will "automatically inherit the components (such as interfaces) of its
device type at the time of creation". Only at that time: editing the type later doesn't change devices
that already exist. Device names must be unique within a site (unless the device belongs to a tenant).

**Device role.** The role is the device's job, and it is entirely yours to name: NetBox's example is "core
switches, distribution switches, and access switches". It matters far beyond tidiness, because Ansible
groups hosts by role (below), and a playbook usually targets a group. The role decides which plays a
device gets.

**Interface and cable.** An interface's name must be unique on its device. An interface can be physical or
virtual (a loopback), and "only physical interfaces may be connected via cables". A cable is "a direct
physical connection between two sets of endpoints (A and B)", so it joins `r1 eth1` to `r2 eth1`, not r1
to r2. NetBox can trace a cable path from either end.

**Prefix and IP address.** A prefix is a subnet, in Classless Inter-Domain Routing (CIDR) notation, with
no host bits set. An IP address object is one host address with its mask, and it can be assigned to an
interface. NetBox arranges addresses under their prefixes by itself. One address per address family can be
the device's **primary IP**, the address used to manage it; the inventory below uses it to log in. The next
reading, `sot-reading-ipam`, is all about this part.

**VLAN.** A VLAN "represents an isolated layer two domain, identified by a name and a numeric ID
(1-4094)", and VLANs are kept in VLAN groups, which set where a VLAN number must be unique. An interface
can carry VLANs untagged (access mode) or tagged.

Storing r1 as many small objects, rather than one page of notes, has an effect you can use: each fact has one
home. The site's name is stored once, on the site, and every device there points at it, so renaming the site
is one edit. The cost is the one you meet next: a thing must exist before something else can point at it.

Most objects also have a **status**. A device's built-in choices include active ("fully operational and in
service") and planned ("planned for future deployment"), and the inventory below filters on it.

### The order things are created in

Objects point at other objects, so they must be created in order: you cannot create a device type before
its manufacturer, or an IP address on an interface that doesn't exist. NetBox's planning guide gives a
recommended order, and the part this module uses reads:

```mermaid
flowchart LR
  S["sites"] --> MF["manufacturers"] --> DT["device types"] --> DR["platforms,<br/>device roles"] --> D["devices<br/>(interfaces copied<br/>from the type)"]
  D --> C["cables"]
  D --> P["prefixes,<br/>IP addresses"]
  D --> V["VLAN groups,<br/>VLANs"]
```

The load lab, `sot-nb-load`, follows the same order in its playbook.

```show
title: Building r1 in NetBox
text: "Step through the objects that describe r1 and its link to r2, as the sot-nb labs record them: each row points at a row it depends on."
simplifies: "Two routers and one link, three tables of three or four columns; the site's, maker's and platform's own rows, ids, tenants and racks are left out. The values are the labs' design (sot-nb-load), which sot-nb-model and sot-nb-load put into NetBox."
scene:
  type: table
  refs: {interfaces: {device: devices}, IP addresses: {interface: interfaces}}
  from: "sot-nb-load's design (gen_design.py, run with python3), as loaded into NetBox 4.7.7"
tables:
  devices:
    columns: [name, site, device type, role]
    rows: []
  interfaces:
    columns: [interface, device, cable]
    rows: []
  IP addresses:
    columns: [address, interface, prefix]
    rows: []
simulate:
  - caption: "The site North Works exists first, then the catalog: r1 is an FRR router (a device type) in the job Core router (a role). r2 is made the same way."
    tables: {devices: {set: [[r1, North Works, FRR router, Core router], [r2, North Works, FRR router, Core router]]}}
    mark: {devices: {r1: ok}}
  - caption: "r1's interfaces are rows of their own, each pointing at r1. A device type with interface templates copies them onto every new device; the labs' FRR router type has none, so the labs create them."
    tables: {interfaces: {set: [[r1 eth2, r1, ""], [r2 eth2, r2, ""]]}}
  - caption: "A cable joins one interface to another, not router to router: r1 eth2 to r2 eth2, labeled r1-r2. NetBox refuses a cable to an interface that doesn't exist."
    tables: {interfaces: {set: [[r1 eth2, r1, "r1-r2, to r2 eth2"], [r2 eth2, r2, "r1-r2, to r1 eth2"]]}}
    mark: {interfaces: {r1 eth2: ok, r2 eth2: ok}}
  - caption: "The link's /31 is a prefix, 10.0.0.0/31. Its two addresses are assigned to the two interfaces; NetBox files each under its prefix by itself."
    tables: {IP addresses: {set: [[10.0.0.0/31, r1 eth2, 10.0.0.0/31 (r1-r2 link)], [10.0.0.1/31, r2 eth2, 10.0.0.0/31 (r1-r2 link)]]}}
    mark: {IP addresses: {10.0.0.0/31: ok, 10.0.0.1/31: ok}}
  - caption: "Nothing on the real r1 has changed. NetBox now holds a complete description that automation can read and turn into configuration."
```

```quiz
question: "You add a third interface, eth3, to the frr-router device type. What happens to r1, which was created from that type last week?"
choices:
  - text: "Nothing: r1 keeps the interfaces it was given when it was created, and eth3 has to be added to r1 separately"
    correct: true
    why: "Devices inherit the type's components at the time of creation; NetBox's documentation says type changes don't apply to existing devices retroactively."
  - text: "r1 gets eth3 at once"
    why: "That would be convenient, but the copy happens only when a device is created."
  - text: "NetBox refuses the change while devices of that type exist"
    why: "The type can be edited; the edit just doesn't reach the devices already made from it."
```

## The REST API and tokens

Everything you can see in NetBox's web interface you can also read and change through its Representational
State Transfer (REST) API, which is how every tool in this module talks to it. You met the style in
`py-net-api`: each kind of object has its own web address (Uniform Resource Locator, URL), and the HTTP
method says what to do. In NetBox, the documentation says, "NetBox's entire REST API is housed under the API
root at `https://<hostname>/api/`":

| Request | Meaning |
|---|---|
| `GET /api/dcim/devices/` | list devices |
| `GET /api/dcim/devices/123/` | read the device whose `id` is 123 |
| `POST /api/dcim/devices/` | create a device (the body is JSON) |
| `PATCH /api/dcim/devices/123/` | change only the fields you send |
| `PUT /api/dcim/devices/123/` | replace the device's fields |
| `DELETE /api/dcim/devices/123/` | delete it |
| `GET /api/dcim/interfaces/?device_id=123` | list only the interfaces of device 123 (a filter) |

What sets REST apart from other styles is "its emphasis on a uniform interface between components". The
table above is that uniform interface in practice. Every kind of object answers the same few methods in the
same way, so a tool that can read devices can read prefixes the same way. Roy Fielding, who described the
style, names the cost as well: a uniform interface "degrades efficiency, since information is transferred in
a standardized form rather than one which is specific to an application's needs" ([Fielding, 2000, ch.
5](https://ics.uci.edu/~fielding/pubs/dissertation/rest_arch_style.htm)).

Why two ways to change an object? HTTP already had PUT, defined "to overwrite a resource with a complete new
body". Several applications needed to change only part of a resource, and earlier HTTP specifications had
mentioned a PATCH method without completely defining it. RFC 5789 defined it. Stretching PUT to cover the
case wasn't an option, the RFC explains: PUT "cannot be reused to do partial changes", because "proxies and
caches, and even clients and servers, may get confused as to the result of the operation" ([RFC 5789
§1](https://www.rfc-editor.org/rfc/rfc5789.html#section-1)). NetBox follows the same split: PUT needs every
mandatory field, while PATCH needs only the field you are changing.

A list comes back wrapped in four fields:

- `count`: how many objects match in total.
- `next` and `previous`: the addresses of the neighboring pages, or `null`.
- `results`: this page's objects.

A page holds 50 objects by default (`PAGINATE_COUNT`), and `?limit=` asks for more, up to `MAX_PAGE_SIZE`,
which defaults to 1000. A script that reads only the first page of a long list quietly misses the rest;
pynetbox, the Python client library for NetBox, fetches every page for you when you call `.all()` or
`.filter()`.

Here is an example adapted from the documentation's own: a request for sites, and its answer. The command
is curl, which sends one HTTP request from the shell:

```text
$ curl -H "Authorization: Bearer nbt_4F9DAouzURLb.zjebxBPzICiPbWz0Wtx0fTL7bCKXKGTYhNzkgC2S" \
       -H "Accept: application/json; indent=4" \
       https://netbox/api/dcim/sites/
{
    "count": 10,
    "next": null,
    "previous": null,
    "results": [...]
}
```

- `-H "Authorization: Bearer nbt_…"` sends the token in the `Authorization` header. This is who you are.
- `-H "Accept: application/json; indent=4"` asks for JSON, indented so a person can read it.
- The last argument is the URL of the site list.
- In the answer, `count` is 10 sites in total and `next` is `null`, so this page has them all.

An object that points at another, such as a device's site, comes back as a short "brief" version of that
object (its `id`, `url`, `name` and `slug`), so you can follow it without a second request. Adding
`?brief=true` to a URL asks for the brief form of the objects themselves.

### Tokens

Reading may be open (that is configurable), but writing always needs a token: a secret string tied to a
NetBox user, sent with every request. NetBox has two kinds:

- **v2 tokens**, introduced in NetBox 4.5, look like `nbt_<key>.<secret>` and go in the header as
  `Authorization: Bearer nbt_<key>.<secret>`. NetBox keeps only a one-way checksum of the secret, so "the
  token plaintext is never stored on the server and thus cannot be retrieved even with database-level
  access".
- **v1 tokens** use `Authorization: Token <token>`; they are deprecated as of NetBox 4.6 and will be
  removed in 5.0, so the labs use v2.

The word Bearer names an HTTP authentication scheme, the one RFC 6750 defines for OAuth 2.0. Its definition
explains how to think about any token sent that way. A bearer token is one where "any party in possession of
the token (a "bearer") can use the token in any way that any other party in possession of it can", and using
it needs no proof of a cryptographic key ([RFC 6750
§1.2](https://www.rfc-editor.org/rfc/rfc6750.html#section-1.2)). Whoever holds the string is you, as far as
NetBox can tell.

The same RFC's first recommendation is to keep such tokens from "unintended
parties", and another is that clients "MUST always use TLS", Transport Layer Security, when
sending one, or an equivalent protection (§5.3). The narrowing below limits what a stolen token can do.

<details class="deeper"><summary>Going deeper: who wrote REST, PATCH and Bearer down</summary>

Roy Fielding described Representational State Transfer in his 2000 doctoral
dissertation at the University of California, Irvine, "Architectural Styles and the Design of Network-based
Software Architectures"; chapter 5 is the one quoted earlier in this section. The PATCH method's RFC 5789 is by L. Dusseault of
Linden Lab and J. Snell, March 2010. The bearer token's RFC 6750 is by M. Jones of Microsoft and D. Hardt,
October 2012.

</details>

A token can be narrowed, which is how you give each tool only what it needs:

- **Write enabled, or not.** Without it, the token allows "read operations (e.g. GET) only". The
  inventory needs only to read; give it a read-only token.
- **Expiry.** A token can stop working at a set time, for a contractor or a one-off job.
- **Allowed IPs.** If you list allowed prefixes, "authentication will fail for any client connecting from
  an IP address outside the defined range(s)".

When a token is needed and missing, NetBox answers with HTTP status 403 (Forbidden) and a body of
`{"detail": "Authentication credentials were not provided."}`. Treat a token like a password: keep it out
of Git and out of the playbook, and pass it in from a file or an environment variable, as the labs do.

### Every change is recorded

NetBox keeps a change log: each time an object is created, updated or deleted, it saves a copy of the
object from before and after the change, with the time and the user. Every API answer carries an
`X-Request-ID` header, and all the changes one request made share that id, so you can ask
`/api/extras/object-changes/?request_id=<id>` exactly what your playbook run did. When two tools edit
the same object, NetBox 4.7 also returns an `ETag` header; sending it back in `If-Match` makes NetBox refuse
your update with 412 (Precondition Failed) if someone changed the object since you read it.

That pair of headers is HTTP's standard answer to an old problem. Two tools read r1, each changes a
different field, and each writes its whole copy back: the second write silently undoes the first. HTTP's
specification says If-Match is most often used "to prevent accidental overwrites when multiple user agents might be
acting in parallel on the same resource (i.e., to prevent the "lost update" problem)"
([RFC 9110 §13.1.1](https://www.rfc-editor.org/rfc/rfc9110.html#section-13.1.1)).

```show
title: Four requests, four answers
text: "A read-only token reads, then tries to write; a script forgets its token; a write-enabled token creates."
simplifies: "From sot-nb-model's NetBox; the read-only token was made for this run and is not shown. Each line is the status code curl printed, then NetBox's answer, cut to a few fields."
scene:
  - {type: terminal, host: "root@ctl: /root/sot", prompt: "#", from: "sot-nb-model, curl on ctl against NetBox 4.7.7 (Dec 21)"}
  - {type: table}
tables:
  "answers":
    columns: [who, request, status]
    rows: []
simulate:
  - caption: "The inventory reads the device list with its read-only token (write_enabled false). NetBox answers 200 with count, next, previous and results."
    run:
      cmd: 'curl -s -w "%{http_code}\n" -H "Authorization: Bearer $RO" "$NETBOX_URL/api/dcim/devices/?limit=1"'
      out: |
        200
        {"count":1,"next":null,"previous":null,"results":1}
      hl: {"200": ok}
    tables: {"answers": {set: [["inventory (read-only)", "GET /api/dcim/devices/", "200"]]}}
  - caption: "The same token tries to change r1. A token without write enabled allows reads only: 403."
    run:
      cmd: 'curl -s -w "%{http_code}\n" -X PATCH -H "Authorization: Bearer $RO" … "$NETBOX_URL/…/devices/1/"'
      out: |
        403
        {"detail":"You do not have permission to perform this action."}
      hl: {"403": bad}
    tables: {"answers": {set: [["inventory (read-only)", "PATCH /api/dcim/devices/1/", "403"]]}}
  - caption: "A script forgot its token, and this NetBox requires one. Also 403, with a different reason."
    run:
      cmd: 'curl -s -w "%{http_code}\n" "$NETBOX_URL/api/dcim/devices/"'
      out: |
        403
        {"detail":"Authentication credentials were not provided."}
      hl: {"403": bad, "Authentication credentials were not provided.": warn}
    tables: {"answers": {set: [["no token", "GET /api/dcim/devices/", "403"]]}}
  - caption: "The loader, with a write-enabled token, creates an IP address. NetBox answers 201 with the new object, its id filled in, and records the change in its change log."
    run:
      cmd: 'curl -s -w "%{http_code}\n" -X POST -H "Authorization: Bearer $NETBOX_TOKEN" … …/ip-addresses/'
      out: |
        201
        {"id":3,"address":"10.255.9.9/32","status":"active"}
      hl: {"201": ok}
    tables: {"answers": {set: [["loader (write)", "POST /api/ipam/ip-addresses/", "201"]]}}
```

```quiz
question: "A script sends GET /api/dcim/interfaces/ and counts the objects in results. It finds 50, but count says 230. Why?"
choices:
  - text: "A page holds 50 objects by default; the rest are on the pages that next points to, or asked for with ?limit="
    correct: true
    why: "PAGINATE_COUNT defaults to 50. A script that reads only the first page quietly misses the rest; pynetbox's .all() and .filter() fetch every page for you."
  - text: "NetBox never returns more than 50 objects from a list, so the other 180 can't be read through the API"
    why: "?limit= asks for more per page, up to MAX_PAGE_SIZE, which defaults to 1000, and next and previous lead to the other pages."
  - text: "The script's token is read-only, and a read-only token sees only the first 50 objects"
    why: "A token without write enabled allows reads only, but it reads everything. Tokens are narrowed by write access, expiry and allowed IPs, not by page size."
```

## NetBox as Ansible's inventory

In `ans-primer` the inventory is a file you write: hosts, their addresses, their groups. With a source of
truth, that file is a second copy of data NetBox already has, and a second copy drifts. The fix is a
**dynamic inventory**: an inventory plugin that asks NetBox for the hosts every time a playbook runs.

Ansible's documentation describes the need in its own words: when hosts come and go, static inventory
files "will not serve your needs". Ansible offers two ways to read an outside system, inventory
scripts and inventory plugins, and the documentation is direct about which to choose: "We recommend
plugins over scripts for dynamic inventory" ([Ansible: Working with dynamic inventory](https://docs.ansible.com/projects/ansible/latest/inventory_guide/intro_dynamic_inventory.html)).
The NetBox one is a plugin.

The netbox.netbox collection, the Ansible collection the NetBox project maintains, ships one:
`netbox.netbox.nb_inventory`. Its configuration is a small YAML file, with the keys the collection's `nb_inventory` page documents
(the address is an example):

```text
plugin: netbox.netbox.nb_inventory
api_endpoint: http://netbox:8080
validate_certs: false
group_by: [sites, device_roles, platforms]
query_filters:
  - status: active
  - has_primary_ip: true
compose:
  ansible_host: primary_ip4
```

Line by line:

- `plugin:` names the plugin; Ansible uses it to know which plugin reads this file.
- `api_endpoint:` is NetBox's address. The token isn't in the file: the plugin can read it from the
  `NETBOX_TOKEN` environment variable, which keeps the secret out of Git.
- `validate_certs: false` skips the HTTPS certificate check; the lab's NetBox speaks plain HTTP.
- `group_by:` makes a group for each value of these fields. With the plugin's default settings the group
  names start with the field, as in the documentation's example `sites_mysite`.
- `query_filters:` are passed to NetBox's API as filters: only devices whose status is active and that have
  a primary IP. The documentation notes that `has_primary_ip` is "a useful way to filter out patch panels
  and other passive devices", which have nothing to log in to.
- `compose:` sets host variables from NetBox's fields: here `ansible_host`, the address Ansible connects to,
  comes from the device's primary IPv4 address.

Running `ansible-inventory -i netbox.yml --graph` prints the groups the plugin built, and a playbook that
says `hosts: device_roles_core-router` then runs on every active core router NetBox knows, today. Add a
router in NetBox and the next run includes it; change its role and it moves to another group, and to
other plays. That is the point, and also the risk: the inventory is now exactly as right as NetBox is.

```show
title: From NetBox devices to Ansible groups
text: "Step through two inventory runs in sot-nb-inventory: one with r3 planned, one with r3 active again."
simplifies: "The plugin's paging, caching and host variables are left out. This lab's ansible.cfg turns the dashes in group names into underscores, with a warning; with Ansible's defaults they keep the dash. The last graph leaves out @ungrouped."
scene:
  - {type: terminal, host: "root@ctl: /root/sot/ansible", prompt: "#", from: "sot-nb-inventory, netbox.yml after Task 1, NetBox 4.7.7 (Dec 21)"}
  - type: tree
    layout: outline
    from: "sot-nb-inventory, ansible-inventory -i netbox.yml --graph (Dec 21)"
    nodes:
      - {id: all, label: "@all"}
      - {id: snw, parent: all, label: sites_north_works}
      - {id: snw1, parent: snw, label: r1}
      - {id: snw2, parent: snw, label: r2}
      - {id: ssr, parent: all, label: sites_south_reservoir}
      - {id: ssr3, parent: ssr, label: r3, hidden: true}
      - {id: dcr, parent: all, label: device_roles_core_router}
      - {id: dcr1, parent: dcr, label: r1}
      - {id: dcr2, parent: dcr, label: r2}
      - {id: der, parent: all, label: device_roles_edge_router, hidden: true}
      - {id: der3, parent: der, label: r3, hidden: true}
simulate:
  - caption: "r1 and r2 are core routers at North Works, active, each with a primary IPv4. r3 is set to planned in NetBox."
    run:
      cmd: 'curl … "$NETBOX_URL/api/dcim/devices/?role=core-router" | jq -r …; curl -X PATCH … (r3: planned)'
      out: |
        r1	core-router	active	192.168.0.1/24	north-works
        r2	core-router	active	192.168.0.2/24	north-works
        {"name":"r3","status":"planned"}
      hl: {"planned": warn}
  - caption: "The inventory asks NetBox only for active devices with a primary IP. r3 is planned, so it is left out: South Reservoir's group is empty, and there is no edge-router group at all."
    run:
      cmd: ansible-inventory -i netbox.yml --graph
      out: |
        @all:
          |--@ungrouped:
          |--@sites_north_works:
          |  |--r1
          |  |--r2
          |--@sites_south_reservoir:
          |--@device_roles_core_router:
          |  |--r1
          |  |--r2
      hl: {"@sites_south_reservoir:": warn}
    mark: {ssr: warn}
  - caption: "r3 is made active again in NetBox. The next run includes it, in its site's group and its role's group, with no inventory file edited."
    run:
      cmd: 'curl -X PATCH … (r3: active); ansible-inventory -i netbox.yml --graph'
      out: |
        {"name":"r3","status":"active"}
        @all:
          |--@sites_north_works:
          |  |--r1
          |  |--r2
          |--@sites_south_reservoir:
          |  |--r3
          |--@device_roles_core_router:
          |  |--r1
          |  |--r2
          |--@device_roles_edge_router:
          |  |--r3
      hl: {"r3": ok}
    add: [ssr3, der, der3]
    mark: {ssr: ok, der: ok}
```

```quiz
question: "A new router is in NetBox, cabled and addressed, but the configuration playbook never touches it. The inventory uses the filters above. What do you check first?"
choices:
  - text: "The device's status, primary IP and role in NetBox, because they decide whether it is in the inventory and which group it lands in"
    correct: true
    why: "The plugin only returns devices that match the query filters, and groups come from fields such as role; ansible-inventory --graph shows the result."
  - text: "The playbook's hosts line, because dynamic inventories ignore groups"
    why: "Groups are exactly what the plugin builds; the hosts line selects one of them."
  - text: "The router's SSH server, because Ansible skipped it after a failed login"
    why: "A failed login shows as unreachable in the run; a host that isn't in the inventory doesn't appear at all."
```

## Drift: which side do you fix?

Sooner or later, NetBox and a router disagree. A script that reads both (NetBox through the API, the router
through its JSON output) lists the differences: an address on the router that NetBox doesn't have, an
interface that is down in one and enabled in the other. Finding drift is mechanical. Deciding what to do about
it is not, and getting it backwards is how a source of truth stops being one.

There are two honest answers, and only a person can pick:

- **The router is wrong.** Someone changed it outside the process: the 3 a.m. fix, a test that was never
  removed. The design still stands, so you fix the router *from* NetBox, by running the same automation
  that configures it normally. Drift gone, and NetBox stays the truth.
- **NetBox is wrong.** The change on the router was right and approved, and nobody recorded it, or the
  design itself had a mistake. Then a person updates NetBox, the change is reviewed like any other, and the
  next automation run finds nothing to do.

The tempting third answer, "copy whatever the router has into NetBox", is the one NetBox's documentation
rules out: "automated import of live network state is strongly discouraged", and "all data created in
NetBox should first be vetted by a human". Copying turns every unreviewed change into the plan. Copying
the other way without looking (always overwrite the router) is safer but can undo a real emergency fix, so
the report goes to a person first in both cases.

```mermaid
flowchart TD
  D["drift report:<br/>NetBox and r1 differ"] --> Q{"Was the change on r1<br/>intended and approved?"}
  Q -- "no, or nobody knows" --> R["fix r1 from NetBox<br/>(run the normal automation)"]
  Q -- yes --> N["a person updates NetBox,<br/>reviewed like any change"]
  N --> A["next run: no changes"]
  R --> A
```

```show
title: One drift report, two answers
text: "sot-nb-reconcile's drift script compares NetBox with r1, r2 and r3 and finds two differences. Each gets a different fix."
simplifies: "The two fixes' own commands (an ip addr del on r3, and the loader run after the design change) are one step each; the report is printed as the script prints it."
scene:
  - {type: terminal, host: "root@ctl: /root/sot/reconcile", prompt: "#", from: "sot-nb-reconcile, drift.py with NetBox 4.7.7 (Parts 1 and 3)"}
  - type: table
    from: "sot-nb-reconcile, report-1.txt and changes.txt"
tables:
  "drift report":
    columns: [where, NetBox says, router says, decision]
    rows: []
simulate:
  - caption: "The script reads the intended state from NetBox and the actual state from each router, and prints what differs."
    run:
      cmd: python3 drift.py | tee report-1.txt
      out: |
        r1 lo 10.255.1.53/32: on the router, not in NetBox
        r3 lo 10.255.0.99/32: on the router, not in NetBox
        2 difference(s)
      hl: {"2 difference(s)": warn}
    tables: {"drift report": {set: [["r1 lo", "(nothing)", 10.255.1.53/32, "?"], ["r3 lo", "(nothing)", 10.255.0.99/32, "?"]]}}
  - caption: "The report goes to a person, not straight into NetBox. 10.255.0.99/32 is in no change record: an unapproved change, so r3 is fixed to match NetBox."
    tables: {"drift report": {set: [["r3 lo", "(nothing)", "(removed)", "fix the router"]]}}
    mark: {"drift report": {r3 lo: ok}}
  - caption: "10.255.1.53/32 is change CHG-0457, approved and done, but never recorded. So a person records it in the design, reviewed like any change, and the loader carries it into NetBox."
    tables: {"drift report": {set: [["r1 lo", 10.255.1.53/32, 10.255.1.53/32, "fix NetBox"]]}}
    mark: {"drift report": {r1 lo: ok}}
  - caption: "The script runs again and finds nothing. NetBox still holds only what people decided."
    run:
      cmd: python3 drift.py
      out: "no drift: NetBox and the routers agree"
      hl: {"no drift": ok}
```

```quiz
question: "The reconcile script finds an extra static route on r2 that isn't in NetBox. Nobody remembers adding it. What do you do?"
choices:
  - text: "Treat it as unapproved: report it, and unless someone shows it was an approved change, remove it by re-running the automation from NetBox"
    correct: true
    why: "NetBox holds the intended state; an unexplained difference is drift on the router, and the fix comes from the source of truth after a person has looked."
  - text: "Add it to NetBox automatically, so the report is clean"
    why: "That makes an unknown change part of the plan; NetBox's documentation asks that data be vetted by a human first."
  - text: "Leave both alone: drift is normal"
    why: "Drift that is left alone means NetBox no longer describes the network, and the next automation run may remove the route at a worse time."
```

## Getting data in: design as code

Clicking forty routers into a web form is the same afternoon of typing this subject set out to remove. So
the labs keep the design in a YAML file in Git, and load it into NetBox with a playbook that uses the
netbox.netbox collection's modules: `netbox_site`, `netbox_device_type`, `netbox_device`,
`netbox_cable`, `netbox_ip_address` and more, one per kind of object. Each task says `state: present`:
make sure this object exists with these fields.

Run the playbook twice and the second run should report `changed=0`: a second run changes nothing. That is
the same idempotence `auto-iac-idempotence` teaches for routers. A change to the network then starts as a
change to the YAML, reviewed in Git like any other (`gitops-primer`), and the playbook carries it into
NetBox.

This is the method these labs follow: the design is a file,
checked before it is loaded (every cable joins interfaces that exist, every address sits in a planned
prefix), loaded by an idempotent playbook, and read back out by the inventory and by scripts. `sot-nb-load`
builds it for the lab's own small network.

```show
title: "A change to the network, as a change to a file"
text: "The path one change takes in these labs, from the YAML design to NetBox and back out."
simplifies: "One change; the recap of the first load is sot-nb-load's Task 1, and changed=0 is its re-run."
scene:
  type: lanes
  from: "sot-nb-load, ansible-playbook load.yml, netbox.netbox 3.24.0 with NetBox 4.7.7 (Dec 21)"
  lanes: [{chg: one change}]
  slots: [{yaml: design YAML}, {review: review in Git}, {check: checks}, {load: load.yml}, {again: run again}]
simulate:
  - caption: "The change starts in the design file, in Git, and is reviewed like any other diff."
    pins: {now: review}
    mark: {chg.yaml: {text: edited, tone: info}, chg.review: {text: approved, tone: ok}}
  - caption: "Before loading, the design is checked: every cable joins interfaces that exist, every address sits in a planned prefix."
    pins: {now: check}
    mark: {chg.check: {text: passed, tone: ok}}
  - caption: "The playbook makes each object present. In sot-nb-load's first run five of its eight tasks changed something: ok=8 changed=5."
    pins: {now: load}
    mark: {chg.load: {text: "ok=8 changed=5", tone: warn}}
  - caption: "Run it again with nothing new in the design: changed=0. That is the proof that NetBox matches the file."
    pins: {now: again}
    mark: {chg.again: {text: changed=0, tone: ok}}
```

```quiz
question: "In these labs, where does a change to the network start?"
choices:
  - text: "As an edit to the design YAML in Git, reviewed like any other diff, checked, then loaded into NetBox by the playbook"
    correct: true
    why: "The design is a file: checked before it is loaded, loaded by an idempotent playbook, and read back out by the inventory and by scripts."
  - text: "In NetBox's web form, so the change is in the source of truth right away"
    why: "Clicking objects into a web form is the same afternoon of typing this subject set out to remove, and it skips the review in Git."
  - text: "On the router first, then copied into NetBox so the records stay current"
    why: "That runs the wrong way. NetBox holds what should be, and Ansible makes the routers match it, not the other way around."
```

## Summary

- NetBox holds the intended state, the design that people agreed. The routers hold the actual state. A
  difference between the two is drift.
- A source of truth needs two things: everyone involved agrees that its data is correct, and the area it covers
  is well defined. Several tools can share the work if everyone agrees which one is authoritative for what.
- NetBox never logs in to a router, pushes configuration or watches the network. In this module Ansible makes
  the routers match NetBox, and a script checks the result.
- NetBox stores a router as many linked objects, so each fact has one home. An object must exist before another
  one can point at it, which sets the order you create them in.
- Every tool reads and changes NetBox through its REST API. Writing always needs a token, and whoever holds the
  token can use it, so give each tool a token that allows only what that tool needs.
- A dynamic inventory asks NetBox for the hosts at every run. A device's status and primary IP decide whether
  it is in the inventory, and its role decides which group, and so which plays, it gets.
- When NetBox and a router disagree, a person decides which side is wrong. Copying the live network into NetBox
  would turn every unreviewed change into the plan.
- The labs keep the design in a file in Git, check it, and load it with a playbook whose second run changes
  nothing.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Intended state | how the network should be: the plan that people agreed | Intended state and actual state |
| Actual state | how the network is right now, as the routers report it | Intended state and actual state |
| Drift | a difference between the intended state and the actual state | Drift: which side do you fix? |
| Source of truth | a store of data that everyone agrees is correct for a clearly defined area | Why one source of truth |
| DCIM | the physical side of NetBox: sites, racks, devices, interfaces and cables | What NetBox is, and what it is not |
| IPAM | the addressing side of NetBox: prefixes, IP addresses, VRFs and VLANs | What NetBox is, and what it is not |
| Device type | the catalog page for one make and model, with its list of interfaces | What NetBox models: one router, object by object |
| Device role | the job a device does in the network, named by you | What NetBox models: one router, object by object |
| Primary IP | the address used to manage a device | What NetBox models: one router, object by object |
| API token | a secret string, tied to a NetBox user, that a program sends with each request | Tokens |
| Change log | NetBox's record of each create, update and delete, with the time and the user | Every change is recorded |
| Dynamic inventory | an Ansible inventory asked for from another system each time a playbook runs | NetBox as Ansible's inventory |

## Check your understanding

1. Your monitoring shows that r4 has an interface up that NetBox lists as disabled. Name the two states
   involved and say which one NetBox holds.

   <details class="deeper"><summary>Answer</summary>

   NetBox holds the intended state (disabled); r4 reports its actual state (up). The difference is drift,
   and a person decides which side is wrong.

   </details>

2. A team has an "IP list" spreadsheet and NetBox, and both are edited. What has to be true before either
   is a source of truth for addresses?

   <details class="deeper"><summary>Answer</summary>

   Everyone involved must agree which one is authoritative, and for which domain. Two edited copies of the
   same data with no rule is the conflicting-sources problem NetBox's planning guide warns about.

   </details>

3. In what order would you create a device type, a device, its manufacturer and the IP address on its
   interface, and why?

   <details class="deeper"><summary>Answer</summary>

   Manufacturer, device type, device, IP address. Each object points at the one before it: the type names
   its manufacturer, the device names its type (and gets its interfaces from it), and the address is
   assigned to one of those interfaces.

   </details>

4. A playbook run fails with HTTP 403 from NetBox on its first task. What are the likely causes?

   <details class="deeper"><summary>Answer</summary>

   No token was sent where one is required, or the token isn't allowed to do this: write disabled for a
   write, expired, or used from an address outside its allowed IPs. Check how the token is passed in and
   its settings in NetBox.

   </details>

5. Why does the inventory filter on `has_primary_ip`?

   <details class="deeper"><summary>Answer</summary>

   Ansible connects to `ansible_host`, which the inventory takes from the primary IP. A device without one
   (a patch panel, a planned router) has nothing to connect to, so it is left out of the inventory.

   </details>

## Where you'll see this

- `sot-reading-ipam`: prefixes and IP addresses in depth, the next free prefix or address, and why IPAM
  must live in one place.
- `sot-nb-model`: enter the lab's network into NetBox, first in the web interface, then through the API.
- `sot-nb-load`: the same network loaded from YAML with the netbox.netbox modules; the second run changes
  nothing.
- `sot-nb-inventory`: NetBox as Ansible's dynamic inventory, grouped by site and role, rendering router
  configuration from NetBox data.
- `sot-nb-ipam`: a new link whose addresses come from NetBox, with no hand edit.
- `sot-nb-reconcile`: a script that compares NetBox with the routers, and drift fixed in the right
  direction.
- `sot-troubleshooting`: tickets with hidden faults in the source of truth and the tools that read it.
- `auto-iac-roles`: a YAML file as the source of truth, before NetBox.

## Reference

- [NetBox documentation: Introduction](https://netboxlabs.com/docs/netbox/introduction/): NetBox "intends to represent the desired state of a network versus its operational state"; "automated import of live network state is strongly discouraged"; data "vetted by a human"; what NetBox is not (monitoring, DNS server, RADIUS server, configuration management, facilities management); "populating external tools"; the three design ideas (intended and actual state, what NetBox is, design rules); the origin story: developed by Jeremy Stretch as a network engineer at DigitalOcean in 2015 to automate its network provisioning, released as open source in June 2016 (Introduction); thousands of organizations, stewarded by NetBox Labs and volunteer maintainers (Introduction).
- [NetBox documentation: Planning Your Move](https://netboxlabs.com/docs/netbox/getting-started/planning/): the definition of a source of truth and its two conditions; conflicting sources, sources with no domain, no source of truth; domains split across tools; "only as good as the data it holds"; the recommended order of object creation (why one source of truth, what NetBox models).
- [NetBox documentation: Device types](https://netboxlabs.com/docs/netbox/models/dcim/devicetype/): "a particular make and model of hardware"; components inherited at creation; changes not applied retroactively (what NetBox models).
- [NetBox documentation: Devices](https://netboxlabs.com/docs/netbox/models/dcim/device/): names unique within a site unless assigned to a tenant; platform; primary IP per address family (what NetBox models).
- [NetBox documentation: Device roles](https://netboxlabs.com/docs/netbox/models/dcim/devicerole/) and [Sites](https://netboxlabs.com/docs/netbox/models/dcim/site/): roles are user-defined (core, distribution, access); a site is usually a building or campus (what NetBox models).
- [NetBox documentation: Interfaces](https://netboxlabs.com/docs/netbox/models/dcim/interface/): names unique to the device; physical and virtual; only physical interfaces take cables; 802.1Q modes (what NetBox models).
- [NetBox documentation: Cables](https://netboxlabs.com/docs/netbox/models/dcim/cable/): "a direct physical connection between two sets of endpoints (A and B)"; tracing (what NetBox models).
- [NetBox documentation: VLANs](https://netboxlabs.com/docs/netbox/models/ipam/vlan/): "an isolated layer two domain, identified by a name and a numeric ID (1-4094)"; VLAN groups (what NetBox models).
- [NetBox documentation: Prefixes](https://netboxlabs.com/docs/netbox/models/ipam/prefix/) and [IP addresses](https://netboxlabs.com/docs/netbox/models/ipam/ipaddress/): a prefix has no host bits; an address is a host address with its mask, assigned to interfaces (what NetBox models).
- [NetBox documentation: REST API Overview](https://netboxlabs.com/docs/netbox/integrations/rest-api/): the API root `/api/`; list and detail endpoints; methods; filtering; brief representations; `count`, `next`, `previous`, `results`; `PAGINATE_COUNT` 50 and `MAX_PAGE_SIZE`; v1 and v2 tokens, `Bearer nbt_<key>.<token>`, the checksum and "never stored"; v1 deprecated in 4.6, removed in 5.0; write enabled, expiry, allowed IPs; the 403 answer; `X-Request-ID`; `ETag` and `If-Match` with 412; the curl example adapted above (the REST API and tokens).
- [NetBox documentation: Miscellaneous parameters](https://netboxlabs.com/docs/netbox/configuration/miscellaneous/): `MAX_PAGE_SIZE` default 1000 (the REST API).
- [NetBox documentation: Change logging](https://netboxlabs.com/docs/netbox/features/change-logging/): before and after copies with time and user; one request id per request; `/api/extras/object-changes/` (every change is recorded).
- [NetBox v4.7 release notes](https://netboxlabs.com/docs/netbox/release-notes/version-4.7/): ETag support for the REST API in v4.7.0 (every change is recorded).
- [netbox.netbox collection: nb_inventory](https://docs.ansible.com/projects/ansible/latest/collections/netbox/netbox/nb_inventory_inventory.html) (collection 3.24.0): `api_endpoint`, the token from `NETBOX_TOKEN`, `group_by` choices, `plurals` and the `sites_mysite` group name, `query_filters`, `has_primary_ip`, `compose` (NetBox as Ansible's inventory).
- [netbox.netbox collection index](https://docs.ansible.com/projects/ansible/latest/collections/netbox/netbox/index.html): the modules named in design as code (getting data in).
- [pynetbox](https://github.com/netbox-community/pynetbox) and its [advanced usage page](https://netboxlabs.com/docs/sdks/pynetbox/advanced/): the Python client for NetBox's API, page fetching for `.all()` and `.filter()`; v2 tokens sent as `Bearer` (the REST API).
- [NetBox documentation: Installation](https://netboxlabs.com/docs/netbox/installation/): Python, PostgreSQL 15+ and Redis 6.0+ for NetBox v4.7 (what NetBox is).
- [Django documentation: SlugField](https://docs.djangoproject.com/en/5.2/ref/models/fields/#slugfield): "Slug is a newspaper term" (Going deeper: where the word slug comes from); NetBox "is built on the Django Python framework" is from the NetBox Introduction's Application Stack.
- R. T. Fielding, ["Architectural Styles and the Design of Network-based Software Architectures"](https://ics.uci.edu/~fielding/pubs/dissertation/top.htm), doctoral dissertation, University of California, Irvine, 2000; [chapter 5, REST](https://ics.uci.edu/~fielding/pubs/dissertation/rest_arch_style.htm), §5.1.5 Uniform Interface: the emphasis on a uniform interface, and its cost in efficiency (the REST API; Going deeper: who wrote REST, PATCH and Bearer down).
- L. Dusseault, J. Snell, ["RFC 5789: PATCH Method for HTTP"](https://www.rfc-editor.org/rfc/rfc5789.html), March 2010: PUT overwrites with a complete new body and can't do partial changes; why a new method (§1) (the REST API; Going deeper: who wrote REST, PATCH and Bearer down).
- M. Jones, D. Hardt, ["RFC 6750: The OAuth 2.0 Authorization Framework: Bearer Token Usage"](https://www.rfc-editor.org/rfc/rfc6750.html), October 2012: the bearer token definition (§1.2); the Bearer scheme in the Authorization header (§2.1); safeguard tokens and always use TLS (§5.3) (tokens; Going deeper: who wrote REST, PATCH and Bearer down).
- R. Fielding, M. Nottingham, J. Reschke (eds.), ["RFC 9110: HTTP Semantics"](https://www.rfc-editor.org/rfc/rfc9110.html), June 2022, STD 97: If-Match and the "lost update" problem (§13.1.1) (every change is recorded).
- [Ansible: Working with dynamic inventory](https://docs.ansible.com/projects/ansible/latest/inventory_guide/intro_dynamic_inventory.html): static inventory "will not serve your needs" when hosts fluctuate; "We recommend plugins over scripts for dynamic inventory" (NetBox as Ansible's inventory).
- [NetBox source: dcim/choices.py](https://github.com/netbox-community/netbox/blob/main/netbox/dcim/choices.py): the device status choices and their descriptions, active and planned (what NetBox models).
- [netbox.netbox collection on GitHub](https://github.com/netbox-community/ansible_modules): modules that define the intended network state in NetBox, and plugins that drive automation from NetBox data (Introduction).
- [Nautobot README](https://github.com/nautobot/nautobot): Nautobot "was initially developed as a fork of NetBox (v2.10.4)" (Introduction).
- J. Schoenwaelder, ["RFC 3535: Overview of the 2002 IAB Network Management Workshop"](https://www.rfc-editor.org/rfc/rfc3535.html), May 2003: operator requirements 2 (configuration distinct from operational state) and 9 (central master databases) (§3) (Introduction).
