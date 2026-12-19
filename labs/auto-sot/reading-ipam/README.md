# Prefixes, addresses and the next free one: IPAM in NetBox

## Before you start

- `sot-primer`: intended and actual state, NetBox's objects, the REST API and tokens. This lesson goes
  deep into one part of it, addressing.
- `basics-ipv4-addressing`, if prefixes and masks are new: what `/24` and `/31` mean.

## The big picture

Every new link needs two addresses, and every new router needs a loopback. Picking them looks easy: find
a gap in the plan and take it. Done by hand, by several people, over years, it is one of the most common
ways a network breaks itself, because two people find the same gap.

IP Address Management (IPAM) is the discipline of keeping one record of which address space exists, what
each part is for, and which addresses are taken. NetBox's IPAM half does this, and it can also *hand out*
the next free prefix or address on request, so a playbook that builds a new link never has to choose one.
This lesson explains the record, then the hand-out. You use both in `sot-nb-ipam`.

```mermaid
flowchart LR
  A["aggregate<br/>10.0.0.0/8"] --> C["container prefix<br/>10.0.12.0/24<br/>core links"]
  A --> L["container prefix<br/>10.255.0.0/24<br/>loopbacks"]
  C --> P1["prefix 10.0.12.0/31<br/>r1 to r2"]
  C --> P2["next free /31<br/>(asked of NetBox)"]
  P1 --> I1["10.0.12.0/31<br/>r1 eth1"]
  P1 --> I2["10.0.12.1/31<br/>r2 eth1"]
  L --> I3["10.255.0.1/32<br/>r1 lo"]
```

## Concepts for this lesson

- **Prefix.** A block of addresses written as an address and a length, such as `10.0.12.0/24`: the
  first 24 bits are fixed and the rest vary. NetBox calls a subnet a prefix.
- **Aggregate.** In NetBox, "a prefix which represents the root of an addressing hierarchy", usually
  the whole block an organization has, such as `10.0.0.0/8`.
- **Container.** A prefix whose status is *container*: it exists only to hold smaller prefixes.
- **Child prefix.** A prefix inside a bigger one. NetBox works out who is inside whom by itself.
- **IP address object.** One address with its mask, such as `10.0.12.0/31`, usually assigned to an
  interface.
- **IP range.** A run of addresses from a start to an end, all with the same mask, such as a Dynamic
  Host Configuration Protocol (DHCP) pool.
- **Utilization.** How full a prefix is, as a percentage.
- **Allocation.** Taking a free prefix or address and recording it as used, in one step.

## Why IPAM has to be one place

NetBox's planning guide describes the failure this lesson is about: where there is no source of truth,
"operators may be just using any (presumed) available IP from a subnet without ever recording its usage".
The word that matters is *presumed*. An engineer looks at a spreadsheet, or pings an address and gets no
answer, and decides it is free.

Both checks lie in ordinary ways. The spreadsheet is a copy, and someone else's copy has a newer row. The
ping proves only that nothing answered just now: the router that owns the address may be switched off, in
a box, waiting to be installed next week; its interface may be down; a firewall may drop the ping. When
that router comes up, two devices claim one address, and the symptoms (traffic that works from some places
and not others) point everywhere except at the cause.

A source of truth for addresses fixes this in two ways. First, there is one record, so "is it free?" has
one answer. Second, taking an address is recorded at the moment it is taken, so the next person who asks
already sees it as used. A planned router that is still in its box has its loopback recorded in NetBox,
so nobody else is offered it.

```show
title: The address that answered no ping
text: An engineer needs one address for a new server in 10.0.30.0/24. A router that owns 10.0.30.5 is on a shelf, waiting to be installed.
simplifies: One subnet, one free-looking address; the server's and router's other settings are left out.
stage:
  nodes:
    eng: {at: [60, 140], icon: "👤", label: engineer}
    net: {at: [320, 140], kind: switch, label: 10.0.30.0/24}
    srv: {at: [580, 40], kind: host, label: new server}
    r9: {at: [580, 250], kind: router, label: r9 (on the shelf)}
  links: [eng-net, net-srv, net-r9]
tables:
  "10.0.30.5":
    columns: [who, believes]
    rows:
      - [design, "r9's address"]
simulate:
  - caption: The engineer pings 10.0.30.5. Nothing answers, because r9 is not plugged in yet.
    send: [{from: eng, to: net, label: "ping 10.0.30.5", color: "#e8590c", drop: "no reply"}]
    tables: {"10.0.30.5": {set: [[engineer, "free (no reply)"]]}}
  - caption: The server is configured with 10.0.30.5. It works, and the engineer moves on.
    send: [{path: [eng, net, srv], label: "10.0.30.5", color: "#e8590c"}]
    tables: {"10.0.30.5": {set: [[server, "mine"]]}}
  - caption: A week later r9 is installed with the address its design gave it. Two devices now answer for 10.0.30.5, and which one a packet reaches depends on whose ARP reply arrived last.
    links: {net:r9: up}
    ports: {srv:net: {text: duplicate, tone: bad}, r9:net: {text: duplicate, tone: bad}}
    tables: {"10.0.30.5": {set: [[r9, "mine"]]}}
  - caption: "With the plan in NetBox, r9's address was recorded when r9 was planned. Asked for a free address, NetBox would never have offered 10.0.30.5."
    ports: {srv:net: null, r9:net: null}
```

```quiz
question: "Why is \"it didn't answer a ping\" not proof that an address is free?"
choices:
  - text: "The device that owns it may be off, not yet installed, or behind a filter that drops pings; only the record of who was given it can say"
    correct: true
    why: "A ping tests what is running right now, the actual state; whether an address is taken is a question about the plan, the intended state."
  - text: "It is proof, as long as you ping twice"
    why: "Twice tests the same thing twice: a router in its box doesn't answer either time."
  - text: "Pings never reach addresses in a /24"
    why: "They do; the problem is what a missing answer means, not whether pings work."
```

## The tree NetBox builds

NetBox keeps addresses in a hierarchy of four kinds of object. Its documentation describes them so:

- **Aggregate:** "the root of an addressing hierarchy", typically "a large swath of public or private
  address space allocated for use by your organization". Each is assigned to the authority it comes from, a
  Regional Internet Registry (RIR) object.
- **Prefix:** "a subnet defined within an aggregate". Prefixes nest inside each other.
- **IP range:** "an arbitrary range of individual IP addresses within a prefix, all sharing the same
  mask", for DHCP pools and the like.
- **IP address:** "an individual IP address along with its subnet mask, automatically arranged beneath its
  parent prefix".

The word *automatically* is the important one. You never tell NetBox that `10.0.12.0/31` belongs under
`10.0.12.0/24`: the documentation says "IP objects in NetBox never need to be manually assigned to the
parent objects". NetBox works the tree out from the addresses themselves, by the ordinary rules of
prefixes, so the order you create them in doesn't matter: create the /24 after the /31 and the /31 still
appears under it.

### Status, and how full a prefix is

A prefix has a status. The built-in choices are *container* ("organizes a set of child prefixes"),
*active* ("provisioned and in use"), *reserved* ("designated for future use") and *deprecated* ("no longer
in use"). Status changes how NetBox measures how full the prefix is, its **utilization**:

- A **container** is measured by its child *prefixes*: how much of its space they cover.
- **Any other** prefix is measured by the *addresses* (and ranges) inside it.

So a links container `10.0.12.0/24` with one /31 in it is nearly empty; give it a hundred /31s and it is
nearly full, whatever addresses those /31s hold. A prefix can also be marked **utilized**, which makes it
report 100% whatever it holds: useful for space handed to someone else to manage.

```show
title: How full is the links container?
text: The same /24 measured two ways, as a container and as an active prefix, while links are added.
simplifies: Three link prefixes and their addresses; the percentages are rounded, and the /24's other children are left out.
stage:
  nodes:
    c: {at: [80, 150], icon: "📦", label: 10.0.12.0/24}
    p1: {at: [400, 40], icon: "🔢", label: 10.0.12.0/31}
    p2: {at: [400, 150], icon: "🔢", label: 10.0.12.2/31}
    p3: {at: [400, 260], icon: "🔢", label: 10.0.12.4/31}
  links: [c-p1, c-p2, c-p3]
tables:
  "utilization of the /24":
    columns: [measured as, counts, result]
    rows:
      - [container, child prefixes, "0 of 256 addresses"]
simulate:
  - caption: The first link's /31 is created inside the container. As a container, the /24 counts the space its child prefixes cover, 2 of its 256 addresses.
    send: [{from: c, to: p1, label: "child", color: "#2b8a3e"}]
    tables: {"utilization of the /24": {set: [[container, child prefixes, "2 of 256, about 1%"]]}}
  - caption: Two more links. Each /31 covers 2 addresses whether or not its addresses have been recorded yet.
    send: [{from: c, to: p2, label: "child", color: "#2b8a3e"}, {from: c, to: p3, label: "child", color: "#2b8a3e"}]
    tables: {"utilization of the /24": {set: [[container, child prefixes, "6 of 256, about 2%"]]}}
  - caption: "Had the /24 been active instead, NetBox would count the IP addresses inside it, not the child prefixes. With no addresses recorded yet, it would show 0% even though three links are planned in it."
    tables: {"utilization of the /24": {set: [[active, IP addresses and ranges, "0 recorded, 0%"]]}}
  - caption: "That is why a block that is carved into smaller prefixes gets the container status: its fill level then tracks what has been allocated from it."
```

```quiz
question: "10.0.40.0/24 has status container. Someone creates ten IP addresses directly in it, and no child prefixes. What utilization does NetBox show for the /24?"
choices:
  - text: "0%: a container is measured by the child prefixes inside it, and it has none"
    correct: true
    why: "NetBox's IPAM documentation says a container's utilization is based on how much of its space child prefixes consume; addresses count only for non-container prefixes."
  - text: "About 4%, ten addresses out of 254"
    why: "That is how an active prefix would be measured; the container status switches the measure to child prefixes."
  - text: "100%, because addresses aren't allowed in a container"
    why: "NetBox allows them; they simply don't count towards a container's utilization."
```

## Duplicates: when NetBox says no

A source of truth for addresses should refuse to record the same address twice. Whether NetBox refuses
depends on where the address lives.

Every prefix, range and address can belong to a **Virtual Routing and Forwarding (VRF)** instance, which
NetBox's documentation describes as "essentially an independent routing table". Two VRFs can legitimately
reuse the same space; that is what VRFs are for. An object with no VRF is in the **global table**. The two
places have different defaults:

| Where | Duplicate prefixes and addresses | Set by |
|---|---|---|
| global table | refused by default | `ENFORCE_GLOBAL_UNIQUE`, default `True` |
| a VRF | allowed by default | the VRF's *enforce unique* flag, off by default |

So in the labs, which keep everything in the global table with NetBox's defaults, a second
`10.0.12.0/31` is refused. Inside a VRF you must switch *enforce unique* on to get the same protection.
Note what this check can and cannot do: it stops two *records* of one address. It cannot stop a router
being configured by hand with an address that NetBox gave to someone else; that is drift, and
`sot-nb-reconcile` finds it.

```show
title: A second 10.0.12.0/31
text: Two loaders try to record the same address, first in the global table and then in a VRF.
simplifies: Two requests each time; the validation error's exact wording is left out.
stage:
  nodes:
    a: {at: [60, 50], icon: "✍", label: loader A}
    b: {at: [60, 250], icon: "✍", label: loader B}
    nb: {at: [440, 150], icon: "📘", label: NetBox}
  links: [a-nb, b-nb]
tables:
  "recorded":
    columns: [address, VRF, by]
    rows: []
simulate:
  - caption: Loader A records 10.0.12.0/31 in the global table.
    send: [{from: a, to: nb, label: "10.0.12.0/31", color: "#1c7ed6"}]
    tables: {"recorded": {set: [[10.0.12.0/31, global, A]]}}
  - caption: Loader B tries the same address in the global table. ENFORCE_GLOBAL_UNIQUE is on by default, so NetBox refuses it with a validation error.
    send: [{from: b, to: nb, label: "10.0.12.0/31", color: "#c92a2a", drop: "duplicate"}]
  - caption: "Now both record it in VRF cust-a, whose enforce unique flag is off. NetBox accepts both: inside a VRF, duplicates are allowed by default."
    send: [{from: a, to: nb, label: "cust-a", color: "#e8590c"}, {from: b, to: nb, label: "cust-a", color: "#e8590c"}]
    tables: {"recorded": {set: [["10.0.12.0/31 (1)", cust-a, A], ["10.0.12.0/31 (2)", cust-a, B]]}}
  - caption: "With enforce unique switched on for cust-a, the second would have been refused too. The protection is a setting; the labs rely on the global default."
```

## A point-to-point link, carved out

A link between two routers needs exactly two addresses. Classic subnets lose two addresses to the network
and broadcast address, so a /30 has four addresses for two hosts. RFC 3021 lets a /31 be used on a
point-to-point link with both of its addresses for the two ends, wasting none, and the labs use /31s for
every router link.

NetBox follows this. The prefix documentation says the first and last addresses of a prefix are
"normally reserved as the network and broadcast addresses", unless the prefix is marked as a pool; NetBox's
code treats every address of an IPv4 /31 or /32 (and IPv6 /127 or /128) as usable, and since NetBox 3.5
both /31 addresses can be assigned to interfaces.

```figure
type: address
title: "A /31 for one link, inside the links container"
note: "Point-to-point /31s from RFC 3021. Values are this lesson's example."
address: "10.0.12.2/31"
binary: true
parts:
  - {name: "container 10.0.12.0/24", bits: 24}
  - {name: "this link's /31", bits: 7, highlight: true}
  - {name: end, bits: 1, about: "0 is one router's end (10.0.12.2), 1 is the other's (10.0.12.3)"}
```

## Asking for the next free one

Here is the step that removes "pick a gap" from the process. NetBox gives every prefix two extra
endpoints in its REST API:

| Request | What it does |
|---|---|
| `GET /api/ipam/prefixes/<id>/available-prefixes/` | lists the free blocks inside the prefix |
| `POST /api/ipam/prefixes/<id>/available-prefixes/` with `{"prefix_length": 31}` | creates the first free child prefix of that length, and returns it |
| `GET /api/ipam/prefixes/<id>/available-ips/` | lists the free addresses inside the prefix |
| `POST /api/ipam/prefixes/<id>/available-ips/` | creates the first free address, and returns it |

`<id>` is the prefix's numeric `id`. A POST body can carry the new object's other fields too, such as its
`status` or `description`, and an address can be assigned to an interface in the same step. An address
comes back with its prefix's mask, so the first free address of `10.0.12.2/31` is `10.0.12.2/31`.
Since NetBox 4.5 the request can ask for a different mask, for example /32 loopbacks out of a /24.

The labs use pynetbox, the Python client library, where the same calls read as one line each:

```text
links = nb.ipam.prefixes.get(prefix="10.0.12.0/24")
p2p = links.available_prefixes.create({"prefix_length": 31, "status": "active"})
a = p2p.available_ips.create()
b = p2p.available_ips.create()
```

- `nb.ipam.prefixes.get(prefix=…)` finds the container by its prefix (one object, or `None`).
- `available_prefixes.create({...})` is the POST to available-prefixes; `prefix_length` is required.
- `available_ips.create()` is the POST to available-ips; called twice on the /31, it returns its two
  addresses, one for each end of the link.

```show
title: A new link, addressed by NetBox
text: A playbook is adding a link between r2 and r3. The links container already holds r1 to r2's /31.
simplifies: The playbook's calls are one arrow each; assigning each address to its interface and pushing the configuration to the routers are left out.
stage:
  nodes:
    pb: {at: [60, 150], icon: "📋", label: playbook}
    nb: {at: [360, 150], icon: "📘", label: NetBox}
    r2: {at: [660, 50], kind: router}
    r3: {at: [660, 250], kind: router}
  links: [pb-nb, nb-r2, nb-r3]
tables:
  "10.0.12.0/24 (container)":
    columns: [child, for]
    rows:
      - [10.0.12.0/31, r1 to r2]
simulate:
  - caption: The playbook asks the container for its first free /31.
    send: [{from: pb, to: nb, label: "POST available-prefixes /31", color: "#1c7ed6"}]
  - caption: NetBox finds 10.0.12.2/31 free, creates it as a prefix, and returns it. The playbook never chose an address.
    send: [{from: nb, to: pb, label: "10.0.12.2/31", color: "#2b8a3e"}]
    tables: {"10.0.12.0/24 (container)": {set: [[10.0.12.2/31, r2 to r3]]}}
  - caption: It asks the new /31 for an address, twice. Both addresses of a /31 are usable, so it gets .2 and then .3.
    send: [{from: pb, to: nb, label: "POST available-ips ×2", color: "#1c7ed6"}, {from: nb, to: pb, label: ".2, .3", color: "#2b8a3e", at: 0.6}]
  - caption: "The addresses are recorded on r2 eth2 and r3 eth1. The configuration the routers get is rendered from these records, so NetBox and the routers agree from the first minute."
    send: [{from: nb, to: r2, label: "10.0.12.2/31", color: "#2b8a3e"}, {from: nb, to: r3, label: "10.0.12.3/31", color: "#2b8a3e"}]
```

### Two clients at once

What if two playbooks ask for the next free /31 at the same moment? Both could read the list of free
blocks, both see `10.0.12.2/31` first, and both create it. NetBox prevents this with a database lock: its
release notes for 3.3 record the change "Enforce advisory locks when allocating available IP addresses to
prevent race conditions", and its API code takes the same kind of lock for available prefixes. A
PostgreSQL advisory lock lets one request at a time through that step. The second request waits, then sees
the first one's prefix as taken, and gets the next free block.

This is the deepest reason IPAM has to be one place. A lock works only if every allocator goes through it.
A team that keeps its own spreadsheet beside NetBox is outside the lock, and the race is back.

```show
title: Two playbooks, one free /31
text: Playbooks A and B each ask the links container for a /31 at the same moment.
simplifies: The lock is shown as NetBox handling one request at a time; how long each waits is not to scale.
stage:
  nodes:
    a: {at: [60, 50], icon: "📋", label: playbook A}
    b: {at: [60, 250], icon: "📋", label: playbook B}
    nb: {at: [400, 150], icon: "📘", label: NetBox}
    db: {at: [680, 150], icon: "🗄", label: PostgreSQL}
  links: [a-nb, b-nb, nb-db]
tables:
  "allocated":
    columns: [prefix, for]
    rows: []
simulate:
  - caption: Both requests arrive. NetBox takes the advisory lock in PostgreSQL for A's request; B's request waits for the same lock.
    send: [{from: a, to: nb, label: "POST /31", color: "#1c7ed6"}, {from: b, to: nb, label: "POST /31", color: "#1c7ed6"}, {from: nb, to: db, label: "lock (A)", color: "#e8590c", at: 0.6}]
    ports: {nb:b: {text: waiting, tone: warn}}
  - caption: Holding the lock, A's request finds 10.0.12.2/31 free, creates it and returns it. Then the lock is released.
    send: [{from: nb, to: a, label: "10.0.12.2/31", color: "#2b8a3e"}]
    tables: {"allocated": {set: [[10.0.12.2/31, A]]}}
  - caption: B's request gets the lock. 10.0.12.2/31 is now taken, so it gets the next free block, 10.0.12.4/31.
    send: [{from: nb, to: db, label: "lock (B)", color: "#e8590c"}, {from: nb, to: b, label: "10.0.12.4/31", color: "#2b8a3e", at: 0.6}]
    ports: {nb:b: null}
    tables: {"allocated": {set: [[10.0.12.4/31, B]]}}
  - caption: "No duplicate, and neither playbook had to know about the other. The same two requests against two spreadsheets would both have taken 10.0.12.2/31."
```

```quiz
question: "Two scripts each call GET available-ips on the same prefix, take the first address in the list, and then POST it to /api/ipam/ip-addresses/ themselves. What can go wrong?"
choices:
  - text: "Both can pick the same address, because reading the free list and creating the address are two separate requests with no lock between them"
    correct: true
    why: "NetBox's lock covers the POST to available-ips, which finds and creates in one step; a read followed by a separate create is outside it. In the global table the second create is then refused as a duplicate, so one script fails."
  - text: "Nothing: GET available-ips reserves the address it lists"
    why: "A GET only reads. Nothing is reserved until an address object is created."
  - text: "NetBox creates two different addresses automatically"
    why: "Each script asked for a specific address of its own choosing; NetBox can't know they meant 'any free one'."
```

## The same idea in Ansible and OpenTofu

The netbox.netbox collection's modules wrap the same endpoints, and here idempotence (a second run
changes nothing) needs care.

**Prefixes.** `netbox_prefix` with `first_available: true`, a `parent` and a `prefix_length` "will get the
first available prefix of the given prefix_length inside the given parent". The collection's own example
asks for a new /24 inside `10.156.0.0/19`.

**Addresses.** `netbox_ip_address` takes a `prefix` instead of an `address`, and its `state` decides what
happens:

| `state` | What the module documentation says | Run the playbook twice |
|---|---|---|
| `present` | "will check if the IP is already created, and return it if true. Otherwise, it will get the next available IP of this prefix and attach it." | the second run finds the address and changes nothing |
| `new` | "will force to get the next available IP in this prefix" ("useful for anycasts", where one address is meant to be recorded more than once) | every run takes another address |

With a `prefix` and `state: present`, the module needs the interface the address is for: it looks for an
address inside that prefix already on that interface, and allocates only if there is none. So a playbook
that gives each new link its addresses should use `state: present` and name the interface. With `state: new`, the playbook is
not idempotent: each run quietly takes another address, and the prefix fills with records nobody uses.

**OpenTofu.** The `e-breuninger/netbox` provider has `netbox_available_prefix` ("the next free child
prefix of the given length inside a parent prefix") and `netbox_available_ip_address` ("allocated from the
next free address of a prefix or IP range"). OpenTofu's state remembers what was allocated, so a second
`tofu apply` changes nothing; the provider's documentation adds that after creation each is "an ordinary"
prefix or address.

```show
title: state present and state new, run twice
text: The same allocation task runs twice, once with each state. It asks for a management address for r3's eth0 from 10.0.0.0/24.
simplifies: One task and one prefix; the task's other fields and the playbook's later tasks are left out.
stage:
  nodes:
    pr: {at: [60, 50], icon: "📋", label: "state: present"}
    nw: {at: [60, 250], icon: "📋", label: "state: new"}
    nb: {at: [420, 150], icon: "📘", label: NetBox}
  links: [pr-nb, nw-nb]
tables:
  "addresses on r3 eth0":
    columns: [task, run 1, run 2]
    rows: []
simulate:
  - caption: "Run 1 with present: the module looks for an address inside 10.0.0.0/24 on r3 eth0, finds none, and allocates the next free one."
    send: [{from: pr, to: nb, label: "find, else allocate", color: "#1c7ed6"}, {from: nb, to: pr, label: "changed", color: "#2b8a3e", at: 0.6}]
    tables: {"addresses on r3 eth0": {set: [[present, "10.0.0.13/24", ""]]}}
  - caption: Run 2 with present finds that address on eth0 and leaves it. The task reports ok, not changed.
    send: [{from: pr, to: nb, label: "find", color: "#1c7ed6"}, {from: nb, to: pr, label: "ok", color: "#2b8a3e", at: 0.6}]
    tables: {"addresses on r3 eth0": {set: [[present, "10.0.0.13/24", "10.0.0.13/24 (same)"]]}}
  - caption: "Now with new, on a fresh copy of the same data. Run 1 allocates the next free address, as present did."
    send: [{from: nw, to: nb, label: "allocate", color: "#e8590c"}, {from: nb, to: nw, label: "changed", color: "#2b8a3e", at: 0.6}]
    tables: {"addresses on r3 eth0": {set: [[new, "10.0.0.13/24", ""]]}}
  - caption: "Run 2 with new does not look first. It allocates again: r3 eth0 now has two address records, and one more free address is gone."
    send: [{from: nw, to: nb, label: "allocate", color: "#c92a2a"}, {from: nb, to: nw, label: "changed", color: "#c92a2a", at: 0.6}]
    tables: {"addresses on r3 eth0": {set: [[new, "10.0.0.13/24", "+ 10.0.0.14/24"]]}}
```

```quiz
question: "A playbook allocates a loopback for each router with netbox_ip_address, prefix 10.255.0.0/24 and state new. You run it three times. What is in NetBox?"
choices:
  - text: "Three loopback addresses per router, because state new takes the next free address on every run"
    correct: true
    why: "The module documentation says new forces a new allocation; present would find the existing address and leave it."
  - text: "One per router: Ansible modules are always idempotent"
    why: "Idempotence is something a module offers for a given state; new is explicitly the state that doesn't check."
  - text: "An error on the second run, because the address exists"
    why: "new never looks for the existing address; it simply allocates the next free one."
```

## IP ranges: space handed to someone else

Some addresses are not given out by NetBox at all. A DHCP server hands out its pool itself, and NetBox
should only record that the pool exists. That is an **IP range**, from a start address to an end address.
A range can be marked **populated**, which makes NetBox act "as though every IP address within it has been
created", so it never offers one of those addresses and refuses individual address records inside it. It
can also be marked **utilized**, so it counts as full. The documentation's own example is a subset of
addresses managed by "an external system of record, such as a DHCP server". That is the domain rule from
`sot-primer` at small scale: the range belongs to the DHCP server, NetBox knows it does, and neither
hands out the other's addresses.

## Check your understanding

1. Why does recording a planned router's loopback in NetBox, months before the router is installed,
   prevent a duplicate address?

   <details class="deeper"><summary>Answer</summary>

   Whether an address is free is a question about the plan. Once the loopback is recorded, NetBox shows
   it as taken and never offers it, even though nothing answers on it yet.

   </details>

2. You create `10.0.50.0/24` as an active prefix, then `10.0.50.0/25` as another active prefix, then an
   address `10.0.50.10/25`. How does NetBox arrange them, and who told it to?

   <details class="deeper"><summary>Answer</summary>

   The /25 sits under the /24 and the address under the /25. Nobody told it: NetBox builds the hierarchy
   from the addresses themselves.

   </details>

3. The same prefix exists twice in NetBox, both in VRF `lab`. Is that an error?

   <details class="deeper"><summary>Answer</summary>

   Not to NetBox: duplicates are allowed inside a VRF unless its *enforce unique* flag is on. Whether it is a
   mistake in the design is a question for a person; switch the flag on if that VRF should never repeat.

   </details>

4. Why should a script allocate an address with one POST to `available-ips` rather than a GET followed by
   its own POST?

   <details class="deeper"><summary>Answer</summary>

   The POST to `available-ips` finds and creates the address in one step under NetBox's lock, so two
   clients can't take the same one. A separate read and create leaves a gap in which another client can
   take the address first.

   </details>

5. Which `state` of `netbox_ip_address` keeps an allocation playbook idempotent, and what must the task
   say so that it works?

   <details class="deeper"><summary>Answer</summary>

   `present`, together with enough to identify the address on the next run, such as the interface it is
   assigned to. `new` allocates another address every run.

   </details>

## Where you'll see this

- `sot-nb-model`: the lab's prefixes and addresses entered by hand and through the API.
- `sot-nb-load`: the containers and addresses loaded from the design file, idempotently.
- `sot-nb-ipam`: the next free /31 for a new link, its two addresses, and both routers configured from
  them with no hand edit.
- `sot-nb-reconcile`: an address on a router that NetBox never gave out, found and fixed.
- `sot-troubleshooting`: tickets that include addressing faults.

## Reference

- [NetBox documentation: IP Address Management](https://netboxlabs.com/docs/netbox/features/ipam/): aggregates, prefixes, IP ranges and IP addresses as quoted; "IP objects in NetBox never need to be manually assigned to the parent objects"; utilization for containers (child prefixes) and other prefixes (addresses and ranges); duplicates per VRF (the tree NetBox builds, duplicates).
- [NetBox documentation: Planning Your Move](https://netboxlabs.com/docs/netbox/getting-started/planning/): "operators may be just using any (presumed) available IP from a subnet without ever recording its usage" (why IPAM has to be one place).
- [NetBox documentation: Prefixes](https://netboxlabs.com/docs/netbox/models/ipam/prefix/): no host bits; the container status; is a pool and the network and broadcast addresses; mark utilized; scope; VLAN (status, a point-to-point link).
- [NetBox documentation: IP addresses](https://netboxlabs.com/docs/netbox/models/ipam/ipaddress/): a host address and its mask, assigned to interfaces; the global table (the tree, duplicates).
- [NetBox documentation: IP ranges](https://netboxlabs.com/docs/netbox/models/ipam/iprange/): populated ranges treated "as though every IP address within it has been created", no individual addresses inside them, marked utilized, the DHCP example (IP ranges).
- [NetBox documentation: VRFs](https://netboxlabs.com/docs/netbox/models/ipam/vrf/): "essentially an independent routing table"; duplicates permitted by default, the enforce unique flag (duplicates).
- [NetBox documentation: Miscellaneous parameters](https://netboxlabs.com/docs/netbox/configuration/miscellaneous/): `ENFORCE_GLOBAL_UNIQUE`, default `True`, prevents duplicate prefixes and addresses in the global table (duplicates).
- [NetBox source: ipam/choices.py](https://github.com/netbox-community/netbox/blob/main/netbox/ipam/choices.py): prefix status choices and their descriptions (status).
- [NetBox source: ipam/models/ip.py](https://github.com/netbox-community/netbox/blob/main/netbox/ipam/models/ip.py): pools and IPv4 /31 and /32 (IPv6 /127 and /128) fully usable; container utilization from child prefixes (a point-to-point link, status).
- [NetBox source: ipam/api/views.py](https://github.com/netbox-community/netbox/blob/main/netbox/ipam/api/views.py): the advisory lock taken for available prefixes and available IPs (two clients at once).
- [NetBox v3.3 release notes](https://netboxlabs.com/docs/netbox/release-notes/version-3.3/): #10282 "Enforce advisory locks when allocating available IP addresses to prevent race conditions" (two clients at once).
- [NetBox v3.5 release notes](https://netboxlabs.com/docs/netbox/release-notes/version-3.5/): #12687 "Allow the assignment of all /31 IP addresses to interfaces" (a point-to-point link).
- [NetBox v4.5 release notes](https://netboxlabs.com/docs/netbox/release-notes/version-4.5/): #21144 a prefix length for IP addresses from the available-ips endpoint (asking for the next free one).
- [RFC 3021: Using 31-Bit Prefixes on IPv4 Point-to-Point Links](https://www.rfc-editor.org/rfc/rfc3021) (a point-to-point link).
- [pynetbox: IPAM](https://netboxlabs.com/docs/sdks/pynetbox/ipam/): `available_ips.list()` and `.create()`, `available_prefixes.create()` with the required `prefix_length`, addresses shown with the prefix's mask (asking for the next free one).
- [netbox.netbox.netbox_prefix](https://docs.ansible.com/projects/ansible/latest/collections/netbox/netbox/netbox_prefix_module.html) (collection 3.24.0): `first_available`, `parent`, `prefix_length`, the 10.156.0.0/19 example (Ansible).
- [netbox.netbox.netbox_ip_address](https://docs.ansible.com/projects/ansible/latest/collections/netbox/netbox/netbox_ip_address_module.html) (collection 3.24.0): `state` present, new and absent as quoted; `prefix` for the next available address (Ansible).
- [netbox.netbox source: module_utils/netbox_ipam.py](https://github.com/netbox-community/ansible_modules/blob/devel/plugins/module_utils/netbox_ipam.py): with a `prefix` and `state: present`, an interface is required and an address in that prefix on that interface is looked for before allocating (Ansible).
- [e-breuninger/netbox provider: netbox_available_prefix](https://github.com/e-breuninger/terraform-provider-netbox/blob/master/docs/resources/available_prefix.md) and [netbox_available_ip_address](https://github.com/e-breuninger/terraform-provider-netbox/blob/master/docs/resources/available_ip_address.md): next free child prefix or address; an ordinary object after creation (OpenTofu).
