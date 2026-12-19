# Intended state, actual state, and one place to keep the truth

## Before you start

This module builds on two earlier ones, and doesn't teach them again:

- `ans-primer`: Ansible's inventory, playbooks, modules and collections. Every lab here runs Ansible.
- `py-net-api`: calling an HTTP API from Python with a token, reading status codes and JSON answers.
  NetBox is an HTTP API first.

Good background, not required: `auto-iac-roles`, where one YAML file, `fabric.yml`, already plays the part
of a source of truth for three routers. This module replaces that file with a real tool.

## The big picture

Ask three people in a network team where router r2's loopback address is written down, and you may get
three answers: a spreadsheet, a wiki page, and "on the router, just log in". Each of them was right once.
When they disagree, nobody knows which one to believe, and a script that reads the wrong one configures
the wrong thing on forty routers at once.

A **source of truth** is the answer to that question: one agreed place that says how the network should
be. This module uses NetBox, an open-source application built for exactly that job. You describe the
network in it (sites, devices, interfaces, cables, addresses), and your automation reads from it instead of
from a spreadsheet or from the routers themselves. This reading lesson has nothing to run; the labs that
follow put NetBox in your lab, offline, next to the routers it describes.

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

NetBox takes a clear position here. Its documentation says that NetBox "intends to represent the desired
state of a network versus its operational state". It is the drawings, not a survey of the building. That
choice shapes everything else in this module: NetBox tells your automation what *should* be configured,
and a separate step compares that with what *is* configured.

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
judgement stays with people, which is why the guide asks that data be checked by a human before it goes in.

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

<details class="deeper"><summary>Going deeper: NetBox's design rules</summary>

NetBox's introduction names three design ideas. *Replicate the real world*: the data model is built to
"accurately reflect a real-world network", which is why a cable joins two interfaces rather than two
devices. *Serve as a source of truth*: the desired-state rule above. *Keep it simple*: "When given a
choice between a relatively simple 80% solution and a much more complex complete solution, the former
will typically be favored." Where the model stops, NetBox has custom fields (an extra field on an existing
kind of object) and plugins (new kinds of object).

</details>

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

A few of these deserve a closer look, because the labs lean on them.

**Device type and device.** A device type is the catalogue page: NetBox's documentation describes it as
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

The load lab, `sot-nb-load`, follows the same order in its playbook, as netbox-lab's loader does.

```show
title: Building r1 in NetBox
text: Step through the objects that together describe one router and one link.
simplifies: Two routers and one link; tenants, racks and custom fields are left out, and r2 is assumed to exist already.
stage:
  nodes:
    site: {at: [60, 40], icon: "🏢", label: site Lab A}
    dtype: {at: [60, 160], icon: "📋", label: device type frr-router}
    role: {at: [60, 280], icon: "🏷", label: role core-router}
    r1: {at: [340, 160], kind: router}
    r2: {at: [620, 160], kind: router}
    ip: {at: [340, 300], icon: "🔢", label: 10.0.12.0/31}
  links: [site-r1, dtype-r1, role-r1, {a: r1, b: r2, a_if: eth1, b_if: eth1}, ip-r1]
tables:
  "NetBox objects":
    columns: [object, value]
    rows: []
simulate:
  - caption: The site exists first. r1 will be placed in it.
    send: [{from: site, to: r1, label: "site", color: "#1c7ed6"}]
    tables: {"NetBox objects": {set: [[site, "Lab A"]]}}
  - caption: The device type says what r1 is made of. Creating r1 from it copies the type's interfaces onto r1, so eth1 and eth2 appear without being typed.
    send: [{from: dtype, to: r1, label: "eth1, eth2", color: "#1c7ed6"}]
    tables: {"NetBox objects": {set: [[device, "r1 (frr-router)"], [interfaces, "r1 eth1, r1 eth2"]]}}
  - caption: The role says what r1 does. It will decide which Ansible group r1 lands in.
    send: [{from: role, to: r1, label: "role", color: "#1c7ed6"}]
    tables: {"NetBox objects": {set: [[role, core-router]]}}
  - caption: A cable joins r1 eth1 to r2 eth1, interface to interface. NetBox refuses a cable to an interface that doesn't exist.
    ports: {r1:eth1: {text: A end, tone: ok}, r2:eth1: {text: B end, tone: ok}}
    tables: {"NetBox objects": {set: [[cable, "r1 eth1 to r2 eth1"]]}}
  - caption: The IP address is assigned to r1 eth1. NetBox files it under its prefix by itself.
    send: [{from: ip, to: r1, label: "on eth1", color: "#2b8a3e"}]
    tables: {"NetBox objects": {set: [["IP address", "10.0.12.0/31 on r1 eth1"]]}}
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

A list comes back wrapped in four fields: `count` (how many match in total), `next` and `previous` (the
addresses of the neighbouring pages, or `null`), and `results` (this page's objects). A page holds 50
objects by default (`PAGINATE_COUNT`), and `?limit=` asks for more, up to `MAX_PAGE_SIZE`, which defaults
to 1000. A script that reads only the first page of a long list quietly misses the rest; pynetbox, the
Python client library for NetBox, fetches every page for you when you call `.all()` or `.filter()`.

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
NetBox user, sent with every request. NetBox has two kinds. **v2 tokens**, introduced in NetBox 4.5, look
like `nbt_<key>.<secret>` and go in the header as `Authorization: Bearer nbt_<key>.<secret>`. NetBox keeps
only a one-way checksum of the secret, so "the token plaintext is never stored on the server and thus
cannot be retrieved even with database-level access". **v1 tokens** use `Authorization: Token <token>`;
they are deprecated as of NetBox 4.6 and will be removed in 5.0, so the labs use v2.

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

```show
title: Three requests, three answers
text: A script with a read-only token, then one with no token, then a loader with a write-enabled token.
simplifies: One NetBox and three short requests; the HTTP details beyond the method, path and status are left out.
stage:
  nodes:
    inv: {at: [60, 40], icon: "📖", label: inventory (read-only)}
    anon: {at: [60, 160], icon: "❔", label: "script, no token"}
    load: {at: [60, 280], icon: "✍", label: loader (write)}
    nb: {at: [460, 160], icon: "📘", label: NetBox}
  links: [inv-nb, anon-nb, load-nb]
tables:
  "answers":
    columns: [who, request, status]
    rows: []
simulate:
  - caption: The inventory reads the device list with its read-only token. NetBox answers 200 with count, next, previous and results.
    send: [{from: inv, to: nb, label: "GET devices", color: "#1c7ed6"}, {from: nb, to: inv, label: "200 + JSON", color: "#c2255c", at: 0.6}]
    tables: {"answers": {set: [[inventory, "GET /api/dcim/devices/", "200"]]}}
  - caption: The same inventory token tries to change a device. A token without write enabled allows reads only, so the change is refused.
    send: [{from: inv, to: nb, label: "PATCH device", color: "#c92a2a", drop: "read-only"}]
    tables: {"answers": {set: [[inventory, "PATCH /api/dcim/devices/7/", refused]]}}
  - caption: "A script forgot its token, and this NetBox requires one. The answer is 403 with Authentication credentials were not provided."
    send: [{from: anon, to: nb, label: "GET devices", color: "#e8590c"}, {from: nb, to: anon, label: "403", color: "#c92a2a", at: 0.6}]
    tables: {"answers": {set: [["no token", "GET /api/dcim/devices/", "403"]]}}
  - caption: The loader, with a write-enabled token, creates an IP address. NetBox answers with the new object, its id filled in, and records the change in its change log.
    send: [{from: load, to: nb, label: "POST ip-addresses", color: "#1c7ed6"}, {from: nb, to: load, label: "new object", color: "#2b8a3e", at: 0.6}]
    tables: {"answers": {set: [[loader, "POST /api/ipam/ip-addresses/", created]]}}
```

## NetBox as Ansible's inventory

In `ans-primer` the inventory is a file you write: hosts, their addresses, their groups. With a source of
truth, that file is a second copy of data NetBox already has, and a second copy drifts. The fix is a
**dynamic inventory**: an inventory plugin that asks NetBox for the hosts every time a playbook runs.

The netbox.netbox collection, the Ansible collection the NetBox project maintains, ships one:
`netbox.netbox.nb_inventory`. Its configuration is a small YAML file. This one is adapted from netbox-lab, PYITE's NetBox test network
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
text: Step through one inventory run. Three devices are in NetBox; only two are active with a primary IP.
simplifies: Three devices and two group fields; the plugin's paging, caching and host variables other than ansible_host are left out.
stage:
  nodes:
    nb: {at: [60, 150], icon: "📘", label: NetBox}
    plug: {at: [320, 150], icon: "🔌", label: nb_inventory}
    play: {at: [580, 150], icon: "📋", label: playbook}
  links: [nb-plug, plug-play]
tables:
  "NetBox devices":
    columns: [device, role, status, primary IP]
    rows:
      - [r1, core-router, active, 10.0.0.11]
      - [r2, core-router, active, 10.0.0.12]
      - [r3, core-router, planned, "(none)"]
  "inventory":
    columns: [group, hosts]
    rows: []
simulate:
  - caption: The playbook starts and Ansible asks the plugin for the inventory. The plugin sends NetBox its filters, status active and has a primary IP.
    send: [{from: plug, to: nb, label: "GET devices?status=active", color: "#1c7ed6"}]
  - caption: NetBox returns r1 and r2. r3 is still planned and has no address, so it isn't in the answer.
    send: [{from: nb, to: plug, label: "r1, r2", color: "#c2255c"}]
  - caption: The plugin builds groups from each device's site and role, and sets ansible_host from the primary IPv4 address.
    tables: {"inventory": {set: [[device_roles_core-router, "r1, r2"], [sites_lab-a, "r1, r2"]]}}
  - caption: "The playbook's hosts: device_roles_core-router means r1 and r2. When r3 is made active with a primary IP in NetBox, the next run includes it, with no inventory file edited."
    send: [{from: plug, to: play, label: "r1, r2", color: "#2b8a3e"}]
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
text: The reconcile script compares NetBox with r1 and r2 and finds two differences. Each gets a different fix.
simplifies: Two routers and two differences; how the script reads each router's JSON is one arrow, and the review of the NetBox change is one step.
stage:
  nodes:
    nb: {at: [60, 150], icon: "📘", label: NetBox}
    chk: {at: [300, 150], icon: "🔍", label: reconcile script}
    r1: {at: [560, 50], kind: router}
    r2: {at: [560, 250], kind: router}
    eng: {at: [300, 300], icon: "👤", label: engineer}
  links: [nb-chk, chk-r1, chk-r2, chk-eng, eng-nb]
tables:
  "drift report":
    columns: [where, NetBox says, router says, decision]
    rows: []
simulate:
  - caption: The script reads the intended state from NetBox and the actual state from each router.
    send: [{from: nb, to: chk, label: "intended", color: "#1c7ed6"}, {from: r1, to: chk, label: "actual", color: "#c2255c"}, {from: r2, to: chk, label: "actual", color: "#c2255c"}]
  - caption: Two differences. r1 eth1 has an address NetBox doesn't know. r2 has a new link NetBox doesn't have, added in an approved change last week.
    tables: {"drift report": {set: [["r1 eth1", 10.0.12.0/31, 10.0.12.4/31, "?"], ["r2 eth3", "(nothing)", 10.0.23.0/31, "?"]]}}
  - caption: The report goes to an engineer, not straight into NetBox. r1's address was a hand-typed test nobody approved, so r1 gets fixed from NetBox.
    send: [{from: chk, to: eng, label: "report", color: "#e8590c"}, {from: chk, to: r1, label: "re-apply", color: "#2b8a3e", at: 0.5}]
    tables: {"drift report": {set: [["r1 eth1", 10.0.12.0/31, 10.0.12.0/31, "fix the router"]]}}
  - caption: r2's link was approved, so the engineer records it in NetBox, where it is reviewed like any change.
    send: [{from: eng, to: nb, label: "add r2 eth3", color: "#2b8a3e"}]
    tables: {"drift report": {set: [["r2 eth3", 10.0.23.0/31, 10.0.23.0/31, "fix NetBox"]]}}
  - caption: "The script runs again and the report is empty. NetBox still holds only what people decided."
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
make sure this object exists with these fields. Run the playbook twice and the second run should report
`changed=0`, the same idempotence `auto-iac-idempotence` teaches for routers. A change to the network
then starts as a change to the YAML, reviewed in Git like any other (`gitops-primer`), and the playbook
carries it into NetBox.

This is the method of netbox-lab, the PYITE project's test network for NetBox: the design is a file,
checked before it is loaded (every cable joins interfaces that exist, every address sits in a planned
prefix), loaded by an idempotent playbook, and read back out by the inventory and by scripts. `sot-nb-load`
builds it for the lab's own small network.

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

- [NetBox documentation: Introduction](https://netboxlabs.com/docs/netbox/introduction/): NetBox "intends to represent the desired state of a network versus its operational state"; "automated import of live network state is strongly discouraged"; data "vetted by a human"; what NetBox is not (monitoring, DNS server, RADIUS server, configuration management, facilities management); "populating external tools"; the three design ideas (intended and actual state, what NetBox is, design rules).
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
- [NetBox source: dcim/choices.py](https://github.com/netbox-community/netbox/blob/main/netbox/dcim/choices.py): the device status choices and their descriptions, active and planned (what NetBox models).
- netbox-lab (PYITE's NetBox test network, `~/Workspace/netbox-lab`, not public): the inventory file shown, design as code and the idempotent loader whose second run reports `changed=0` (NetBox as Ansible's inventory, getting data in).
