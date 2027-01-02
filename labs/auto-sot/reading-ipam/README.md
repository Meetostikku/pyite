# Prefixes, addresses and the next free one: IPAM in NetBox

## Introduction

**What IPAM is, and the problem it solves.** Every new link needs two addresses, and every new router needs a loopback. Picking them looks easy: find
a gap in the plan and take it. Done by hand, by several people, over years, it goes wrong in a simple way:
two people find the same gap.

IP Address Management (IPAM) is the discipline of keeping one record of which address space exists, what
each part is for, and which addresses are taken. NetBox's IPAM half does this, and it can also *hand out*
the next free prefix or address on request, so a playbook that builds a new link never has to choose one.
This lesson explains the record, then the hand-out. You use both in `sot-nb-ipam`.

`sot-primer`, the first lesson of this module, told NetBox's story: a tool that holds the intended state of
a network, so that automation reads it from one place. This lesson takes one part
of that record, the addresses, and goes into it in depth.

**Where it came from.** The problem is older than any IPAM tool, and two documents in this lesson mark it.
Giving two hosts the same address has long caused trouble that is hard to diagnose: Request for Comments
(RFC) 5227, by S. Cheshire of
Apple, July 2008, opens with it ([RFC 5227](https://www.rfc-editor.org/rfc/rfc5227.html)), and the first
section below shows the check it added and why that check can't help the person planning.

The second is private address space. RFC 1918 was published in February 1996, by Y. Rekhter of Cisco Systems and four
co-authors ([RFC 1918](https://www.rfc-editor.org/rfc/rfc1918.html)). It lets any organization use its
blocks without asking a registry, so nobody outside keeps the record of what you have used ("Why nobody
else keeps the record", below). The history of Classless Inter-Domain Routing (CIDR), of Shared Address
Space and of /31 links is in the "Going deeper" folds, next to the rules it explains.

**Where this lesson fits.** This is the second lesson of the module "NetBox as the source of truth",
after `sot-primer`. It is a reading with nothing to run. The labs that follow use it: `sot-nb-model` and
`sot-nb-load` record the lab's prefixes and addresses, `sot-nb-ipam` asks NetBox for the next free /31, and
`sot-nb-reconcile` finds an address that NetBox never gave out.

## Before you start

- `sot-primer`: intended and actual state, NetBox's objects, the REST API and tokens. This lesson goes
  deep into one part of it, addressing.
- `basics-ipv4-addressing`, if prefixes and masks are new: what `/24` and `/31` mean.

The section on Ansible and OpenTofu also assumes that you know what a playbook, a module and OpenTofu's
state are.

## The big picture

The card below shows the difference between picking by hand and asking one record.

```show
title: "Two people, one gap; or one request"
text: "sot-nb-ipam's links container, with the two /31s already used, and a new r2–r3 link to address."
simplifies: "The container's children as in sot-nb-ipam before Task 1; the two people are the lesson's story."
scene:
  type: tree
  layout: outline
  from: "sot-nb-ipam, available-prefixes and new_link.py, NetBox 4.7.7"
  nodes:
    - {id: c, label: "10.0.0.0/24 links"}
    - {id: p1, label: "10.0.0.0/31 r1–r2", parent: c}
    - {id: p2, label: "10.0.0.2/31 r1–r3", parent: c}
    - {id: p3, label: "10.0.0.4/31 r2–r3", parent: c, hidden: true}
    - {id: a1, label: "10.0.0.4 r2 eth3", parent: p3, hidden: true}
    - {id: a2, label: "10.0.0.5 r3 eth3", parent: p3, hidden: true}
simulate:
  - caption: "The two links in use fill 10.0.0.0/30. Everything from 10.0.0.4 up is free."
    mark: {p1: {text: active, tone: muted}, p2: {text: active, tone: muted}, c: {text: "free from .4", tone: info}}
  - caption: "By hand, two engineers each look at the plan, see the same gap, and both take 10.0.0.4/31 for different links. Nothing stops them."
    mark: {c: {text: "picked twice", tone: bad}}
  - caption: "With IPAM, new_link.py asks NetBox for the next free /31 instead. NetBox creates it and returns it: 10.0.0.4/31, recorded at once, so the next request gets a different one."
    add: [p3]
    mark: {c: {text: "handed out once", tone: ok}, p3: {text: new, tone: ok}}
  - caption: "Then one request per end for the next free address in the new /31: both are usable, and each keeps the /31 mask."
    add: [a1, a2]
    mark: {a1: ok, a2: ok}
```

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
- **Virtual Routing and Forwarding (VRF) instance.** An independent routing table. An address or prefix that
  belongs to no VRF is in the **global table**. The section on duplicates explains why the difference matters.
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

That experience made it into an RFC. RFC 5227 opens by saying that "accidentally configuring two Internet
hosts with the same IP address has often been an annoying and hard-to-diagnose problem" ([RFC 5227
§1](https://www.rfc-editor.org/rfc/rfc5227.html#section-1)). Its answer is a check made on the link itself:
before using an address, a host broadcasts an Address Resolution Protocol (ARP) Probe, which asks "Is anyone
using this address?".

That catches a clash at the last moment, on the link where it happens. It can't help the person planning,
because a router that is still in its box has no way to answer a probe either. Only a record can speak for a
device that isn't there yet.

A source of truth for addresses fixes this in two ways. First, there is one record, so "is it free?" has
one answer. Second, taking an address is recorded at the moment it is taken, so the next person who asks
already sees it as used. A planned router that is still in its box has its loopback recorded in NetBox,
so nobody else is offered it.

### Why nobody else keeps the record

The address space in this lesson, 10.0.0.0/8, comes with that job built in. With concern that globally
unique addresses would run out, RFC 1918 set aside three blocks for private networks: 10.0.0.0/8,
172.16.0.0/12 and 192.168.0.0/16. An organization may use them **without any coordination with the
Internet's address registries**. That is the point: no form to file, no one to ask, and so no one outside
who knows which of those addresses you have used.

RFC 1918 names the cost itself. Because every organization uses the same blocks, merging two private
networks into one may leave some addresses not unique, and the hosts that clash must be renumbered. It even
says why that will happen: "companies tend to merge" ([RFC 1918
§4](https://www.rfc-editor.org/rfc/rfc1918.html#section-4)). Its advice was to choose sub-blocks at random
from the private pool, to make a clash less likely. Inside one organization, though, nothing random helps:
the only thing that says an address is taken is the organization's own record, which is what IPAM is.

Public addresses work the other way round. They come down a hierarchy: the Internet Assigned Numbers
Authority (IANA) serves the Regional Internet Registries (RIRs), and the RIRs serve local registries and
other customers. One of that system's stated goals is "to maintain a registry of allocations to ensure
uniqueness", so that addresses "are not allocated to more than one party at the same time" ([RFC 7020
§2](https://www.rfc-editor.org/rfc/rfc7020.html#section-2)). Inside your 10.0.0.0/8 nobody does that job for
you. An IPAM tool is a small registry of your own, with the same goal.

<details class="deeper"><summary>Going deeper: 100.64.0.0/10, the block that looks private but isn't</summary>

Sooner or later someone runs short of 10.0.0.0/8 and notices another block that is never routed on the
Internet: 100.64.0.0/10. It looks like a fourth private block. It is not, and the reason is a useful
lesson in what "private" means.

The block comes from RFC 6598, published in April 2012 as Best Current Practice (BCP) 153. Its five authors
worked at Time Warner Cable, Rogers Communications, CableLabs, Telstra and Frontier Communications ([RFC
6598](https://www.rfc-editor.org/rfc/rfc6598.html)). By then Internet service providers had a problem RFC
1918 could not solve. They wanted to put a translator, a Carrier-Grade Network Address Translation (CGN)
device, between their customers and the Internet, so that many customers could share one public address.
That needs addresses for the links between the CGN and each customer's own router, the Customer Premises
Equipment (CPE).

RFC 6598 says the private space that already existed "causes operational issues when used
in this context". Its test is that a provider may use RFC 1918 space on those links only if it knows the CPE
works correctly with the same block on both its inside and outside interfaces, or knows that the block is not
used on the subscriber side. Otherwise it "cannot safely use" RFC 1918 space, which is "typically the case in
an unmanaged service, where subscribers provide their own CPE and number their own internal network".

So RFC 6598 set aside a separate block, **100.64.0.0/10**, called **Shared Address Space**. Its rules are
narrower than RFC 1918's:

- It is for service provider networks, to number the links between CGN devices and customers' routers.
- Packets with these addresses "MUST NOT be forwarded across Service Provider boundaries", and routes to
  it must not be announced across them either. Providers must filter both on the way in.
- Anyone who uses it for something else "is likely to experience problems implementing or connecting to
  CGN service".

That last rule is the one that matters inside an enterprise. The block is not spare private space for
when 10.0.0.0/8 feels crowded: it was set aside so that one particular kind of box, a provider's CGN, can
count on it. A network that borrows it for offices is borrowing addresses that someone else's equipment
expects to own, and the RFC's warning is exactly that such a network is likely to have trouble when it
meets a CGN.

NetBox records the difference in its data model. Every aggregate belongs to an RIR object, and an RIR object
has a **private** flag that "designates this RIR as an authority for private/local IP space only (e.g. an
RFC)". NetBox's own example suggests one RIR per authority: a real registry for the public space an
organization was given, and an RIR called "RFC 1918" for the internal space, each with its aggregates.

The same documentation names RFC 1918 and RFC 6598 together as space "set aside for internal use". If your
network really does use Shared Address Space (a service provider's, for example), give it its own RIR and
its own aggregate, so nobody mistakes it for ordinary private space when they plan the next site.

</details>

```show
title: Free to use, so nobody else is counting
text: "RFC 1918's private blocks, and the record-keeping they leave to each organization (RFC 1918 §2–§5)."
simplifies: "The RFC's reasoning in five steps, with two organizations; its rules for routing and DNS outside the private network are left out."
stage:
  nodes:
    reg: {at: [260, 30], icon: "🌐", label: Internet registries}
    orga: {at: [40, 200], icon: "🏢", label: organization A}
    orgb: {at: [480, 200], icon: "🏢", label: organization B}
    ipam: {at: [40, 380], kind: server, label: A's own IPAM}
  links:
    - reg-orga
    - reg-orgb
    - {orga-orgb: merge}
    - orga-ipam
tables:
  "RFC 1918":
    columns: [point, what it says]
    rows: []
simulate:
  - caption: "The worry in 1996: globally unique address space would be exhausted (RFC 1918 §2)."
    ports: {reg:orga: {text: running out, tone: warn}}
    tables: {"RFC 1918": {set: [[the problem, unique space running out]]}}
  - caption: "The decision: three blocks for private use, 10.0.0.0/8, 172.16.0.0/12 and 192.168.0.0/16 (RFC 1918 §3)."
    ports: {reg:orga: null, orga:reg: {text: private blocks, tone: ok}, orgb:reg: {text: private blocks, tone: ok}}
    tables: {"RFC 1918": {set: [[the blocks, "10/8, 172.16/12, 192.168/16"]]}}
  - caption: "Any organization may use them without coordination with an Internet registry, so no registry records who uses what (RFC 1918 §3)."
    ports: {reg:orga: {text: no record, tone: muted}, reg:orgb: {text: no record, tone: muted}}
    tables: {"RFC 1918": {set: [[who records use, no registry]]}}
  - caption: "The cost: merge two private networks and some addresses may not be unique. The hosts that clash are renumbered (RFC 1918 §4)."
    send: [{from: orga, to: orgb, label: same addresses, color: "#c92a2a", drop: not unique}]
    ports: {orgb:orga: {text: renumber, tone: bad}}
    tables: {"RFC 1918": {set: [[on a merge, clashes; renumber]]}}
  - caption: "The RFC's advice is to pick sub-blocks at random (RFC 1918 §5). Inside one network only its own record, its IPAM, says what is taken."
    send:
      - {from: orga, to: ipam, label: "is it taken?"}
      - {from: ipam, to: orga, label: taken / free, at: 0.8, color: "#2b8a3e"}
    ports: {orgb:orga: null, orga:ipam: {text: own record, tone: ok}}
    tables: {"RFC 1918": {set: [[inside one network, your own record]]}}
```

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

<details class="deeper"><summary>Going deeper: from classes to CIDR, or why a prefix carries its length</summary>

Every prefix in this lesson is written with a slash and a number. That notation is younger than IP
addressing itself, and the reason it exists explains why a tool like NetBox can arrange a tree at all.

In the early Internet, the length of the network part was not written down: it was built into the address.
The first few bits of an address said which **class** it was in, and the class fixed how long the network
part was: 8 bits for **Class A**, 16 for **Class B**, 24 for **Class C**. An organization got a whole
class-sized network.

By November 1991 this was worrying enough that the Internet Engineering Task Force (IETF) set up a group to
look at it, the Routing and Addressing group. RFC 4632, the current description of what replaced classes,
lists the three problems the group identified when it met in January 1992, and says the first two were
expected to become critical between 1993 and 1995 ([RFC 4632
§2](https://www.rfc-editor.org/rfc/rfc4632.html#section-2)):

1. "Exhaustion of the Class B network address space", because there was no size in between: a Class C, with at
   most 254 hosts, "is too small", while a Class B, with up to 65,534, was "too large for most organizations"
   but the best fit available.
2. "Growth of routing tables in Internet routers beyond the ability of current software, hardware, and people
   to effectively manage".
3. The eventual exhaustion of the whole 32-bit address space.

The fix was **Classless Inter-Domain Routing (CIDR)**, first specified in RFC 1519 in September 1993 (by V.
Fuller, T. Li, J. Yu and K. Varadhan) and restated in RFC 4632 in August 2006. CIDR drops the classes. A
prefix is any "power of two-sized block", written as an address, a slash, and "a decimal value between 0 and
32 that describes the number of significant bits". Because the length is no longer implied by the address,
it has to travel with it: RFC 4632 points out that "prefix lengths must be explicitly carried in routing
protocols". 10.0.0.0/8 was once simply "network 10", a legacy Class A; now /8 is only its length.

It was never meant to last this long. RFC 4632 says the plan "was intended to be a relatively short-term
response, lasting approximately three to five years", while something more permanent was designed. It adds
that CIDR "has far outlasted its anticipated lifespan".

Two things in CIDR matter for IPAM:

- **Blocks are aligned.** A /31 always starts on an even address, a /30 on a multiple of four, a /24 on a
  multiple of 256. That is why one prefix is either wholly inside another or wholly outside it, never half
  in. NetBox's tree depends on this: "is A inside B?" always has a clean yes or no.
- **Blocks aggregate.** RFC 4632 calls aggregation "the only commonly understood method for reducing
  routing state": a provider with 10.24.0.0/13, its own example, announces that one route instead of one
  per customer block inside it. Inside one organization, the same idea is why you carve address space by
  purpose and place. The labs keep every router link inside `10.0.0.0/24` and every loopback inside
  `10.255.0.0/24`, so a filter, a summary route or a firewall rule can name each group with one prefix. A
  plan that hands out links from wherever there happens to be a gap loses that.

NetBox's containers are the record of those decisions. An aggregate says "this is all we have"; a container
says "this part is for links" or "this part is for site 3"; the prefixes inside are the actual uses. When
you lay out containers on bit boundaries that match how you want to summarize, the tree in NetBox and the
summaries in your routing say the same thing.

</details>

<details class="deeper"><summary>Going deeper: how NetBox works out who is inside whom</summary>

"NetBox works the tree out by itself" is not magic, and knowing how it does it explains some behavior that
otherwise looks odd.

NetBox stores each prefix and address in PostgreSQL using the database's own network types: a prefix
column is of type `cidr` and an address column of type `inet`. So the database itself understands that
`10.0.12.2/31` lies inside `10.0.12.0/24`.

In NetBox's code, a prefix finds its parents with a lookup called `net_contains` ("which prefixes contain
me?") and its children with `net_contained` ("which prefixes do I contain?"), each with an "or equal" form.
No prefix stores a pointer to its parent. Each question is asked fresh, from the addresses themselves. That
is why creation order doesn't matter: the /24 created after the /31 is found the moment anyone asks the /31
for its parents.

NetBox does keep two cached numbers on each prefix, its **depth** and its count of **children**, so that
the prefix list can indent and count quickly. They are marked not editable, because they are derived from
the addresses, not entered.

Two rules shape the tree:

- **Containment is per VRF.** The parent and child lookups filter on the VRF, so `10.0.12.0/31` in a VRF is
  not a child of `10.0.12.0/24` in the global table, even though the addresses say it would be. The same
  addresses in two VRFs are two separate trees. (Container utilization is counted the same way, from child
  prefixes in the same VRF.)
- **Aggregates do not overlap.** NetBox's documentation says aggregates "cannot overlap with one another:
  They can only exist side-by-side." Prefixes may nest as deep as you like; aggregates are the flat row of
  roots at the top. Each aggregate is assigned to the RIR object it comes from, which is how NetBox can
  show you all your RFC 1918 space separately from public space.

</details>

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
text: "The same /24 measured two ways, as a container and as an active prefix, while links are added."
simplifies: "A lesson prefix, 10.0.12.0/24, made for this run. Utilization is what NetBox's prefix list shows, read here with its own get_utilization() in nbshell; the command is shortened."
scene:
  - {type: terminal, host: "root@netbox: nbshell", prompt: ">>>", from: "throwaway prefixes in sot-nb-ipam's NetBox 4.7.7 (Dec 21)"}
  - {type: table}
tables:
  "utilization of 10.0.12.0/24":
    columns: [status, holds, utilization]
    rows: []
simulate:
  - caption: "The container is created empty: no child prefixes, nothing used."
    run:
      cmd: "nbshell: print(p.status, p.get_utilization(), [children], child IP count)"
      out: "container 0.0 [] 0"
    tables: {"utilization of 10.0.12.0/24": {set: [[container, nothing yet, "0%"]]}}
  - caption: "The first link's /31 is taken from it. As a container, the /24 counts the space its child prefixes cover: 2 of its 256 addresses, 0.78%."
    run:
      cmd: "nbshell: print(p.status, p.get_utilization(), [children], child IP count)"
      out: "container 0.78125 ['10.0.12.0/31'] 0"
      hl: {"0.78125": info}
    tables: {"utilization of 10.0.12.0/24": {set: [[container, "1 /31, 0 addresses", "0.78%"]]}}
  - caption: "Two more links: three /31s cover 6 of 256 addresses, 2.34%. No address has been recorded in any of them yet; the prefixes alone count."
    run:
      cmd: "nbshell: print(p.status, p.get_utilization(), [children], child IP count)"
      out: "container 2.34375 ['10.0.12.0/31', '10.0.12.2/31', '10.0.12.4/31'] 0"
      hl: {"2.34375": info}
    tables: {"utilization of 10.0.12.0/24": {set: [[container, "3 /31s, 0 addresses", "2.34%"]]}}
  - caption: "Two addresses are recorded in the links. A container ignores them: still 2.34%."
    run:
      cmd: "nbshell: print(p.status, p.get_utilization(), [children], child IP count)"
      out: "container 2.34375 ['10.0.12.0/31', '10.0.12.2/31', '10.0.12.4/31'] 2"
      hl: {"2.34375": info}
    tables: {"utilization of 10.0.12.0/24": {set: [[container, "3 /31s, 2 addresses", "2.34%"]]}}
  - caption: "Now the /24 is set to active. NetBox counts its addresses instead, 2 of its 254 usable ones: 0.79%, as if the three planned links weren't there. Set back to container, it says 2.34% again."
    run:
      cmd: "nbshell: print(p.status, p.get_utilization(), [children], child IP count)"
      out: "active 0.7874015748031495 ['10.0.12.0/31', '10.0.12.2/31', '10.0.12.4/31'] 2"
      hl: {"active 0.7874015748031495": warn}
    tables: {"utilization of 10.0.12.0/24": {set: [[active, "3 /31s, 2 addresses", "0.79%"]]}}
    mark: {"utilization of 10.0.12.0/24": {active: warn}}
```

<details class="deeper"><summary>Going deeper: why the active /24 said 0.79%, not 0.78%</summary>

Look closely at the two numbers in the card above. As a container, three /31s gave 2.34375%, which is 6
out of 256. As an active prefix, two addresses gave 0.7874%, which is 2 out of **254**, not 256. The two
measures don't just count different things; they divide by different totals. Reading NetBox's
`get_utilization()` explains both, and the rules are worth knowing before you build a report or an alert
on them.

1. **Marked utilized wins.** If the prefix's *mark utilized* box is ticked, the method returns 100 at
   once, whatever is inside.
2. **A container** adds up the sizes of its child prefixes (in the same VRF) and divides by its own full
   size. Every address counts, the network and broadcast addresses included, because a child prefix can
   sit anywhere in the block. That is the 6 out of 256.
3. **Any other prefix** counts the addresses it holds, and divides by the addresses that are *usable* in
   it. For an ordinary IPv4 prefix, NetBox leaves out the first and last (network and broadcast), which is
   where 254 comes from. (NetBox's code treats every address of a prefix marked as a pool, and of an IPv4
   /31 or /32, as usable.)
4. **Ranges count first.** Inside a non-container prefix, IP ranges marked utilized are counted as fully
   used. If they already cover the whole prefix, the answer is 100. Otherwise NetBox adds the individual
   addresses that lie outside those ranges, so an address isn't counted twice, and caps the result at 100.

Two practical consequences follow.

- **A utilization number is only as good as the status.** The same /24 read 2.34% or 0.79% depending on one
  field. A dashboard that alarms at "80% full" on the links container will work only if that container's
  status is *container*; set it to *active* and it measures recorded addresses, which in a links container
  are a different thing from the /31s that are actually taken.
- **"Full" is not "no space left".** A container can show 50% and still refuse a request for a /25, if the
  free half is scattered in small pieces. Utilization counts addresses; whether a block of a given size is
  free is a question for `available-prefixes`, which a later fold explains.

</details>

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

<details class="deeper"><summary>Going deeper: the addresses that are allowed to repeat</summary>

Even in the global table, with `ENFORCE_GLOBAL_UNIQUE` on, NetBox accepts some duplicate addresses on
purpose. The reason is that some addresses are *meant* to exist in more than one place.

Think of a default gateway shared by two routers. Hosts on a subnet are given one gateway address, say
the subnet's `.1`. Two routers both stand ready to answer for it, and a redundancy protocol decides which
one does at any moment. The open standard for this is the Virtual Router Redundancy Protocol (VRRP);
there are vendor protocols for the same job too, such as Cisco's Hot Standby Router Protocol ([RFC 2281](https://www.rfc-editor.org/rfc/rfc2281.html)). VRRP was first published in April 1998, to remove the "single
point of failure" of a network whose hosts know only one default router
([RFC 2338 §1](https://www.rfc-editor.org/rfc/rfc2338.html#section-1)).

Or think of an anycast service, an idea C. Partridge, T. Mendez and W. Milliken of BBN described in 1993 for
the case where a user wants a service and "does not particularly care which server is used" ([RFC
1546](https://www.rfc-editor.org/rfc/rfc1546.html)). It is a service where several servers in different
places all answer on the same address and routing decides which of them each client reaches. In both cases
one address really is configured on several devices, and a source of truth that refused to record that would
be wrong.

NetBox handles this with the address's **role**. Its documentation lists the roles: loopback, secondary,
anycast, VIP (a general-purpose virtual IP address), VRRP, and three more named after other
gateway-redundancy protocols. In NetBox's code, every one of these except loopback and secondary is listed
as "exempt from unique address enforcement": anycast, VIP, VRRP and the other three.

The check is careful about both sides. A duplicate is accepted only if the new address has one of those roles
**and** every existing copy has one too. An anycast address can share a value with another anycast
address, but not with an ordinary interface address; that would still be refused as "Duplicate IP address
found in global table".

This is the second gap in NetBox's protection, next to the VRF default. Give every copy of an address an
exempt role, anycast or VIP for example, and NetBox records them all. That is right for a real shared
gateway, and wrong everywhere else. NetBox's documentation also recommends assigning shared virtual
addresses to a redundancy group object (NetBox models the gateway protocols as groups) rather than directly
to interfaces, so the record shows the address is shared by the group rather than owned by each router
separately.

When a duplicate turns up in NetBox, the role field is one of the first places to look.

NetBox has two more address checks that bite when you record by hand. When an IPv4 address is assigned to
an interface, NetBox refuses one that is the network address of its own mask, such as `10.0.12.0/24` (the
message says it "is a network ID, which may not be assigned to an interface"), and one that is the
broadcast address, such as `10.0.12.255/24`. The network check is skipped for /31 and /32, which is what
lets `10.0.12.0/31` sit on a router's link.

And if an address falls inside an IP range marked populated, a new record of it is refused with "Cannot
create IP address ... inside range ...", which the last section of this lesson comes back to.

</details>

```show
title: A second 10.0.12.0/31
text: "The same address is posted twice, three times over: in the global table, in a VRF with enforce unique off, and in one with it on."
simplifies: "Each line is the status code curl printed, then NetBox's answer cut to its id and address. The two VRFs, open and strict, were made for this run."
scene:
  - {type: terminal, host: "root@ctl: /root", prompt: "#", from: "throwaway prefixes in sot-nb-ipam's NetBox 4.7.7 (Dec 21)"}
  - {type: table}
tables:
  "second POST of 10.0.12.0/31":
    columns: [where, answer]
    rows: []
simulate:
  - caption: "In the global table the first POST is created; the second is refused, because ENFORCE_GLOBAL_UNIQUE is on by default."
    run:
      cmd: "for i in 1 2; do curl … -X POST …/ip-addresses/ -d '{\"address\": \"10.0.12.0/31\"}'; done"
      out: |
        [201] {"id":11,"address":"10.0.12.0/31"}
        [400] {"address":["Duplicate IP address found in global table: 10.0.12.0/31"]}
      hl: {"Duplicate IP address found in global table": bad}
    tables: {"second POST of 10.0.12.0/31": {set: [[global table, "400 duplicate"]]}}
  - caption: "In VRF open, whose enforce unique flag is off (the default for a VRF), both are created: two records of one address."
    run:
      cmd: same two POSTs, with "vrf" set to open
      out: |
        [201] {"id":12,"address":"10.0.12.0/31"}
        [201] {"id":13,"address":"10.0.12.0/31"}
      hl: {"[201] {\"id\":13": warn}
    tables: {"second POST of 10.0.12.0/31": {set: [["VRF open (enforce unique off)", "201 created"]]}}
    mark: {"second POST of 10.0.12.0/31": {"VRF open (enforce unique off)": warn}}
  - caption: "In VRF strict, with enforce unique on, the second is refused again. The protection is a setting; the labs rely on the global default."
    run:
      cmd: same two POSTs, with "vrf" set to strict
      out: |
        [201] {"id":14,"address":"10.0.12.0/31"}
        [400] {"address":["Duplicate IP address found in VRF strict: 10.0.12.0/31"]}
      hl: {"Duplicate IP address found in VRF strict": ok}
    tables: {"second POST of 10.0.12.0/31": {set: [["VRF strict (enforce unique on)", "400 duplicate"]]}}
```

```quiz
question: "Two records of 10.0.12.0/31 are posted into the same VRF, whose enforce unique flag was left at its default. What does NetBox do?"
choices:
  - text: "Accepts both: inside a VRF duplicates are allowed until enforce unique is switched on"
    correct: true
    why: "The flag is off by default. Only the global table refuses duplicates by default, through ENFORCE_GLOBAL_UNIQUE."
  - text: "Refuses the second, as it would in the global table"
    why: "The global table and a VRF have different defaults; a VRF needs its flag switched on to get the same protection."
  - text: "Accepts the first and silently drops the second"
    why: "NetBox either stores the record or answers with an error; with the flag off it stores both."
```

```quiz
question: "NetBox refused a duplicate address. Does that stop an engineer from typing that address onto a router by hand?"
choices:
  - text: "No: the check stops two records of one address, not what is configured on a device; that mismatch is drift, and sot-nb-reconcile finds it"
    correct: true
    why: "NetBox only knows what is recorded in it. Comparing records with the routers' real configuration is the reconcile lab's job."
  - text: "Yes: NetBox pushes a block to every router"
    why: "NetBox stores data; it doesn't change device configuration by itself."
  - text: "Yes: the router asks NetBox before it accepts an address"
    why: "Routers don't consult NetBox; the automation that reads NetBox does."
```

```quiz
question: "In the global table, with ENFORCE_GLOBAL_UNIQUE on, 10.0.20.1/24 is already recorded on r1 eth4 with no role. Someone records 10.0.20.1/24 again, on r2 eth4, with role VRRP. What does NetBox do?"
choices:
  - text: "Refuses it: a duplicate is allowed only when the new address and every existing copy have a role exempt from unique enforcement"
    correct: true
    why: "VRRP is one of the exempt roles, but the existing copy has no role. NetBox's check looks at both sides, so the second record is refused as a duplicate."
  - text: "Accepts it, because VRRP addresses are exempt from unique enforcement"
    why: "The new address's role is exempt, but the copy already recorded is an ordinary address, and NetBox checks that too."
  - text: "Accepts it and changes r1's copy to role VRRP"
    why: "NetBox never edits another record to make a new one fit; it accepts or refuses the new one."
```

## A point-to-point link, carved out

A link between two routers needs exactly two addresses. Classic subnets lose two addresses to the network
and broadcast address, so a /30 has four addresses for two hosts. RFC 3021 lets a /31 be used on a
point-to-point link with both of its addresses for the two ends, wasting none, and the labs use /31s for
every router link.

NetBox follows this. The prefix documentation says the first and last addresses of a prefix are
"normally reserved as the network and broadcast addresses", unless the prefix is marked as a pool; NetBox's
code treats every address of an IPv4 /31 or /32 (and IPv6 /127 or /128) as usable, and since NetBox 3.5.4
both /31 addresses can be assigned to interfaces.

<details class="deeper"><summary>Going deeper: why a /31 was off limits, and the same story in IPv6</summary>

For years, the shortest subnet on a router link was a /30, and the reason was not stubbornness. In a classic
subnet, two host values are taken. The host part made of all zeros names the network itself, and the host
part made of all ones is the subnet's **directed broadcast** address: a packet sent to it is meant for every
host on that subnet.

RFC 3021 puts it plainly: these two addresses "have historically been associated with network and broadcast
addresses". A /31 has exactly two host values, all zeros and all ones. Under the classic rules, both were
reserved, and nothing was left for the routers.

RFC 3021, published in December 2000 by A. Retana, R. White, V. Fuller and D. McPherson, made the case that
on a point-to-point link those two roles don't make sense. One of the four, V. Fuller, was also an author of
CIDR. A link with exactly two ends has no "everyone else on the subnet" to broadcast to. So the RFC changes
the rules for /31s only:

- Both addresses are hosts. A packet to either one is for the router that has that address configured.
- Directed broadcast to the subnet is simply not possible on a /31 link.
- Anything that does need to broadcast on the link "MUST" use the **limited broadcast** address,
  255.255.255.255, which never leaves the link anyway.

The saving was the reason for the effort. Each link uses "two addresses instead of four", and the RFC's
own example counts 1000 addresses saved across 500 links, "the equivalent of four class C address spaces".
In the labs, the links container 10.0.0.0/24 can hold 128 /31 links, where a /30 plan would fit 64.

RFC 3021 also carries a warning that still matters: "a point-to-point link in which only one end supports
the use of 31-bit prefixes may not operate correctly". Both ends of a /31 have to understand it. The labs'
FRR routers run OSPF over /31s on every link, as the series design shows; when you plan /31s in NetBox for a
network with other equipment, check each device type first. NetBox records the /31 either way; it can't know what the
routers will accept.

**IPv6 tells the same story a decade later.** RFC 4291 says "there are no broadcast addresses in IPv6",
but it does reserve the first address of every subnet, the one whose interface identifier is all zeros,
as the **Subnet-Router anycast** address: packets sent to it "will be delivered to one router on the
subnet". RFC 6164 (April 2011) records that an earlier RFC "discourages the use of 127-bit prefix
lengths due to conflicts with the Subnet-Router anycast addresses", and then reverses the advice: "Routers
MUST support the assignment of /127 prefixes on point-to-point inter-router links", with the anycast address
switched off on such links. Its reasons are defensive ones:

- **Neighbor cache exhaustion.** On a /64 link, a flood of packets sent to unassigned addresses can make a
  router create a neighbor cache entry for each one, until the cache is used up. RFC 6164 says "assigning /127 subnets eliminates it completely": there are only two addresses, both in use.
- **Ping-pong.** On links without Neighbor Discovery, a packet for an unused address in the link's prefix
  can be passed back and forth between the two routers. RFC 6164 notes that "a forwarding loop may
  occur on a point-to-point link with a prefix length shorter than 127".

NetBox's code follows the same rules in one place. For an ordinary IPv4 prefix it skips the first and last
addresses when looking for a free one; for an ordinary IPv6 prefix it skips only the first, the
Subnet-Router anycast address; and for IPv4 /31 and /32, and IPv6 /127 and /128, it treats every address
as usable.

</details>

```show
title: "A /30 against a /31 for the same link"
text: "The r2–r3 link from sot-nb-ipam, addressed both ways."
simplifies: "Four addresses from 10.0.0.4; the /31 assignments are sot-nb-ipam's, the /30 row shows the classic rule."
scene: {type: table, from: "sot-nb-ipam, new_link.py's addresses (NetBox 4.7.7); RFC 3021"}
tables:
  "10.0.0.4 to 10.0.0.7":
    columns: [address, as a /30, as a /31]
    rows:
      - [10.0.0.4, network address, r2 eth3]
      - [10.0.0.5, r2 end, r3 eth3]
      - [10.0.0.6, r3 end, "free: the next /31"]
      - [10.0.0.7, broadcast address, "free: the next /31"]
simulate:
  - caption: "As a classic /30, the first and last addresses are the network and broadcast addresses: four addresses for two ends."
    mark: {"10.0.0.4 to 10.0.0.7": {10.0.0.4: {as a /30: muted}, 10.0.0.7: {as a /30: muted}, 10.0.0.5: {as a /30: info}, 10.0.0.6: {as a /30: info}}}
  - caption: "RFC 3021 lets a point-to-point link use a /31 with both addresses for the ends. NetBox gave r2 eth3 10.0.0.4/31 and r3 eth3 10.0.0.5/31."
    mark: {"10.0.0.4 to 10.0.0.7": {10.0.0.4: {as a /31: ok}, 10.0.0.5: {as a /31: ok}}}
  - caption: "The other two addresses stay free for the next link: across every core link, a /31 plan uses half the space a /30 plan does."
    mark: {"10.0.0.4 to 10.0.0.7": {10.0.0.6: {as a /31: info}, 10.0.0.7: {as a /31: info}}}
```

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

```quiz
question: "Why do the labs give every router link a /31 rather than a /30?"
choices:
  - text: "RFC 3021 lets both addresses of a /31 be the two ends of a point-to-point link, so none are lost; a /30 spends two of its four on network and broadcast"
    correct: true
    why: "Four addresses for two hosts against two for two. NetBox treats every address of a /31 as usable, so it records the links the same way."
  - text: "NetBox refuses /30 prefixes for links"
    why: "It doesn't; a /30 is recorded like any prefix. Only its first and last addresses are treated as network and broadcast."
  - text: "A /30 can't be used on a router link"
    why: "It can, and long was the classic way. It just wastes two addresses per link."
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
Since NetBox 4.5.1 the request can ask for a different mask, for example /32 loopbacks out of a /24.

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

<details class="deeper"><summary>Going deeper: why the free list comes in odd sizes, and which block you get</summary>

In `sot-nb-ipam`, before the new link exists, the links container `10.0.0.0/24` holds two /31s, and a GET
to its `available-prefixes` answers with this list:

```text
10.0.0.4/30
10.0.0.8/29
10.0.0.16/28
10.0.0.32/27
10.0.0.64/26
10.0.0.128/25
```

At first sight that is an odd way to say "everything from 10.0.0.4 up is free". It follows from the CIDR
rule that blocks are aligned. NetBox takes the container, subtracts every child prefix in it, and turns
what is left into the fewest aligned blocks, in address order (in NetBox's code, a set of addresses from
the netaddr library, read out with `iter_cidrs()`).

The free space starts at 10.0.0.4. The largest aligned block that can start there is a /30, four addresses,
because 10.0.0.4 is a multiple of 4 but not of 8. The next free address is 10.0.0.8, a multiple of 8 but not
of 16, so the next block is a /29. Each block is twice the size of the one before, until the /25 fills the
top half of the /24. Six blocks, 252 addresses, the 256 of the /24 minus the four the two links use.

When you POST with a `prefix_length`, NetBox walks that same list from the top and takes **the first block
big enough** to hold what you asked for. It then allocates the requested length at the start of that
block. In code, it compares lengths, not sizes: a block can hold the request if the requested length is
equal to or longer than the block's length. With the list above:

- Ask for a /31: the first block, 10.0.0.4/30, is big enough, so you get **10.0.0.4/31**. That is what
  `new_link.py` received.
- Ask for a /29: 10.0.0.4/30 is too small, so NetBox moves on, and 10.0.0.8/29 fits exactly. You get
  **10.0.0.8/29**, and the small hole at 10.0.0.4 stays free for the next /31 or /30.

This is **first fit by address**, not best fit. NetBox does not search for the smallest hole that fits;
it takes the lowest-addressed one. In a container where everything is the same size, such as one /31 per
link, that is exactly what you want: links pack in from the bottom with no gaps. In a container where you
mix sizes, first fit can leave small holes that only small requests will ever fill, which is one more
reason to keep a separate container for each size of thing: links in one, loopbacks in another, server
subnets in a third.

Three more things the API does here, from NetBox's code:

- **Several at once.** The POST body may be a list. `[{"prefix_length": 31}, {"prefix_length": 31}]`
  asks for two /31s in one request, both allocated under the same lock.
- **All or nothing.** Before creating anything, NetBox checks that every requested block can be found. If
  not, it answers HTTP 409 with "Insufficient resources are available to satisfy the request", and creates
  none of them. A playbook should treat that answer as "this container is full", not as a bug to retry.
- **The VRF comes from the parent.** A prefix allocated this way is put in its parent's VRF, so a
  container in a VRF hands out prefixes in that same VRF.

</details>

```show
title: A new link, addressed by NetBox
text: "The same calls in the lab sot-nb-ipam, where new_link.py gives the r2–r3 link its addresses. Its links container, 10.0.0.0/24, already holds the r1–r2 and r1–r3 /31s."
simplifies: "The script's lookups (is there already a prefix for this link, which interface is r2 eth3) are left out; each POST and its answer is one pair of arrows. Pushing the configuration to the routers is sot-nb-inventory's job."
scene:
  type: ladder
  parties: [{script: new_link.py on ctl}, {netbox: NetBox API}]
  from: "sot-nb-ipam, new_link.py (pynetbox) with NetBox 4.7.7, first run"
simulate:
  - caption: "The script asks the links container for its first free /31, described r2-r3 link."
    send:
      - {from: script, to: netbox, label: "POST …/prefixes/2/available-prefixes/", pdu: {proto: HTTP POST, prefix_length: "31", status: active, description: r2-r3 link}}
  - caption: "NetBox finds 10.0.0.4/31 free, the start of the first free block, creates it as a prefix and returns it. The script never chose an address."
    send:
      - {from: netbox, to: script, label: "prefix 10.0.0.4/31"}
    mark: {script: "created prefix"}
  - caption: "It asks the new /31 for an address for r2 eth3. Both addresses of a /31 are usable, so it gets the first, with the prefix's mask."
    send:
      - {from: script, to: netbox, label: "POST …/available-ips/ (r2 eth3)"}
      - {from: netbox, to: script, label: "10.0.0.4/31 on r2 eth3", at: 0.8}
  - caption: "The same for r3 eth3: the other address. Each is recorded on its interface in the same request, so the configuration rendered from NetBox agrees with it from the first minute."
    send:
      - {from: script, to: netbox, label: "POST …/available-ips/ (r3 eth3)"}
      - {from: netbox, to: script, label: "10.0.0.5/31 on r3 eth3", at: 0.8}
    mark: {script: "both ends addressed"}
```

```quiz
question: "The links container's free list starts 10.0.0.4/30, 10.0.0.8/29, 10.0.0.16/28. A script POSTs to available-prefixes with prefix_length 29. Which prefix does NetBox create?"
choices:
  - text: "10.0.0.8/29: NetBox takes the first free block big enough for a /29, and 10.0.0.4/30 is too small"
    correct: true
    why: "Allocation is first fit in address order. The /30 holds only four addresses, so NetBox moves on to the /29, which fits exactly, and leaves 10.0.0.4/30 free."
  - text: "10.0.0.4/29, starting where the free space starts"
    why: "A /29 must start on a multiple of 8. 10.0.0.4/29 is not an aligned block, and its first half is already in use."
  - text: "10.0.0.16/29, the start of the first block bigger than a /29"
    why: "NetBox doesn't skip a block that fits exactly; the /29 at 10.0.0.8 is the first big enough."
```

### Two clients at once

What if two playbooks ask for the next free /31 at the same moment? Both could read the list of free
blocks, both see `10.0.12.2/31` first, and both create it. NetBox prevents this with a database lock: its
release notes for 3.3 record the change "Enforce advisory locks when allocating available IP addresses to
prevent race conditions", and its API code takes the same kind of lock for available prefixes. A
PostgreSQL advisory lock lets one request at a time through that step. The second request waits, then sees
the first one's prefix as taken, and gets the next free block.

The race is worth guarding against because of what the request means. In HTTP's terms, an allocation is not
idempotent. The specification calls a method idempotent when the effect of sending a request several times
is the same as sending it once, and says that PUT, DELETE and the read-only methods are; POST isn't on that
list ([RFC 9110 §9.2.2](https://www.rfc-editor.org/rfc/rfc9110.html#section-9.2.2)).

Every "next free one" is meant to give a new answer. So two requests must be kept apart, and a request that
is sent twice by accident may take two blocks. The lock solves the first problem. The second is the caller's
to solve, and the Ansible section below shows how.

This is the deepest reason IPAM has to be one place. A lock works only if every allocator goes through it.
A team that keeps its own spreadsheet beside NetBox is outside the lock, and the race is back.

<details class="deeper"><summary>Going deeper: what an advisory lock is, and what it does not cover</summary>

A database already has locks of its own: it locks a row while one transaction changes it, so another can't
change it at the same moment. Those locks don't help here. The danger is not two requests changing the
*same* row. It is two requests each *inserting a new row*, `10.0.12.2/31`, after each read the free list and
saw that block free. There is no existing row to lock.

PostgreSQL has a tool for exactly this, the **advisory lock**. Its documentation describes "locks that have
application-defined meanings", called advisory "because the system does not enforce their use; it is up to
the application to use them correctly". A lock is just a number. PostgreSQL doesn't know or care what it
protects. The application agrees with itself that "whoever holds lock 100100 may allocate prefixes", and
every code path that allocates takes that lock first.

NetBox's numbers sit in one table in its source code: 100100 for available prefixes, 100200 for available
IP addresses, 100300 for virtual local area network (VLAN) numbers, 100400 for autonomous system numbers, and a few more for jobs and data
syncs. The comment above them explains the odd values: each is "arbitrary and unique so that it is easily
searchable in query logs". That is why the statement log in the card below could be read at a glance:
`pg_advisory_lock(100100)` can only mean "allocating a prefix".

The functions in that log behave as PostgreSQL's documentation says:

- `pg_advisory_lock(key)` "obtains an exclusive session-level advisory lock, waiting if necessary". The
  second request doesn't fail; it waits, which is why both clients got an answer.
- `pg_advisory_unlock(key)` releases it. A session-level lock is otherwise "held until explicitly released
  or the session ends", so NetBox releases it explicitly at the end of the step.
- There is also `pg_try_advisory_lock(key)`, which returns `false` at once instead of waiting. NetBox's
  allocation does not use it, so a busy allocator slows down rather than failing.

Now the limits, which follow straight from "the system does not enforce their use":

- **Only code that asks for the lock is protected.** NetBox takes lock 100100 in the `available-prefixes`
  POST, and its code also wraps ordinary prefix creation through the API in the same lock. But a
  script that GETs the free list and then POSTs a specific prefix makes two requests. The lock is released
  between them, so another client can slip in, as the quiz below shows.
- **Anything outside NetBox is outside the lock.** A spreadsheet, a second NetBox, or an engineer typing on a
  router never asks PostgreSQL for anything. In the global table, the duplicate check is the backstop: the
  second record of one address is refused. On a device, nothing stops it except comparing NetBox with the
  network, which is `sot-nb-reconcile`.

</details>

```show
title: Two playbooks, one free /31
text: "Two clients, A and B, ask the links container for a /31 at the same moment. PostgreSQL's statement log shows what NetBox did."
simplifies: "Two curl requests started together stand in for two playbooks. The log is cut to the lock and insert statements, with their column lists left out; log_statement = all was switched on for this run only."
scene:
  - {type: terminal, host: "root@ctl, then pg's log", prompt: "#", from: "throwaway prefixes in sot-nb-ipam's NetBox 4.7.7 (Dec 21), log_statement = all"}
  - {type: table}
tables:
  "allocated":
    columns: [prefix, for]
    rows: [[10.0.12.0/31, "already taken"]]
simulate:
  - caption: "Both requests arrive together. Each asks PostgreSQL for the same advisory lock, number 100100. One gets it; the other's SELECT waits."
    run:
      cmd: "docker logs pg   # the statements NetBox sent"
      out: |
        statement: SELECT pg_advisory_lock(100100)
        statement: SELECT pg_advisory_lock(100100)
      hl: {"pg_advisory_lock(100100)": warn}
  - caption: "Holding the lock, the first request finds the first free /31, inserts it, and unlocks."
    run:
      cmd: "  (log, continued)"
      out: |
        statement: INSERT INTO "ipam_prefix" (…) …
        statement: SELECT pg_advisory_unlock(100100)
      hl: {"pg_advisory_unlock(100100)": ok}
  - caption: "Now the waiting request has the lock. The first one's prefix is taken, so it inserts the next free block."
    run:
      cmd: "  (log, continued)"
      out: |
        statement: INSERT INTO "ipam_prefix" (…) …
        statement: SELECT pg_advisory_unlock(100100)
      hl: {"pg_advisory_unlock(100100)": ok}
  - caption: "The two answers: B was through first this time and got 10.0.12.2/31, A the next block, 10.0.12.4/31. No duplicate, and neither client knew about the other."
    run:
      cmd: "(curl … A &) ; (curl … B &) ; wait   # POST …/available-prefixes/"
      out: |
        {"B":"10.0.12.2/31"}
        {"A":"10.0.12.4/31"}
      hl: {"10.0.12.2/31": ok, "10.0.12.4/31": ok}
    tables: {"allocated": {set: [[10.0.12.2/31, B], [10.0.12.4/31, A]]}}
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
text: "The same allocation task runs twice, once with each state. It asks for an address for r3's eth1 from a lesson prefix, 10.0.13.0/24."
simplifies: "One task in a throwaway playbook; its netbox_url and token lines are left out. Between the two pairs of runs the address was deleted, so both start from the same data."
scene:
  - {type: terminal, host: "root@ctl: /root/sot/ansible", prompt: "#", from: "throwaway prefixes in sot-nb-ipam's NetBox 4.7.7 (Dec 21), netbox.netbox netbox_ip_address"}
  - {type: table}
tables:
  "addresses on r3 eth1 in 10.0.13.0/24":
    columns: [state, after run 1, after run 2]
    rows: []
simulate:
  - caption: "The task: data names the prefix and the interface, not an address."
    run:
      cmd: grep -A2 netbox_ip_address alloc.yml
      out: |
              netbox.netbox.netbox_ip_address:
                data: {prefix: 10.0.13.0/24, assigned_object: {device: r3, name: eth1}}
                state: present
  - caption: "Run 1 with present: the module looks for an address inside 10.0.13.0/24 on r3 eth1, finds none, and takes the next free one. Run 2 finds it and reports ok."
    run:
      cmd: ansible-playbook alloc.yml; ansible-playbook alloc.yml
      out: |
        TASK [r3 eth1 address from 10.0.13.0/24] ***************************************
        changed: [localhost]
        TASK [r3 eth1 address from 10.0.13.0/24] ***************************************
        ok: [localhost]
      hl: {"ok: [localhost]": ok}
    tables: {"addresses on r3 eth1 in 10.0.13.0/24": {set: [[present, 10.0.13.1/24, "10.0.13.1/24 (same)"]]}}
  - caption: "The same two runs with state: new. Run 2 doesn't look first: it allocates again and reports changed."
    run:
      cmd: ansible-playbook alloc.yml; ansible-playbook alloc.yml
      out: |
        TASK [r3 eth1 address from 10.0.13.0/24] ***************************************
        changed: [localhost]
        TASK [r3 eth1 address from 10.0.13.0/24] ***************************************
        changed: [localhost]
      hl: {"changed: [localhost]": warn}
  - caption: "r3 eth1 now has two address records, and one more free address is gone. Every further run takes another."
    run:
      cmd: "curl … \"…/ip-addresses/?parent=10.0.13.0/24\" | jq -r …"
      out: |
        10.0.13.1/24 on r3 eth1
        10.0.13.2/24 on r3 eth1
      hl: {"10.0.13.2/24 on r3 eth1": bad}
    tables: {"addresses on r3 eth1 in 10.0.13.0/24": {set: [[new, 10.0.13.1/24, "+ 10.0.13.2/24"]]}}
    mark: {"addresses on r3 eth1 in 10.0.13.0/24": {new: warn}}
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

```show
title: "What the two flags on an IP range change"
text: "A DHCP server's pool recorded in NetBox as an IP range, and what NetBox does with it under each flag."
simplifies: "The two flags from NetBox's documentation; a range's other fields (VRF, role, status) are left out."
scene: {type: table}
tables:
  "an IP range for a DHCP pool":
    columns: [flag, NetBox then, so]
    rows:
      - [neither, "records that the pool exists", "a note; the flags do the rest"]
      - [populated, "acts as if every address exists", "offers none, refuses records"]
      - [utilized, "counts the range as full", utilization reports it used]
simulate:
  - caption: "A plain range records that the pool is there, from its start address to its end address. The two flags decide what NetBox does with its addresses."
    mark: {"an IP range for a DHCP pool": {neither: warn}}
  - caption: "Populated: NetBox treats every address in the range as created, so it never offers one and refuses an address record inside it. The DHCP server keeps its pool."
    mark: {"an IP range for a DHCP pool": {populated: ok}}
  - caption: "Utilized: the range counts as fully used in the prefix's utilization, so the numbers match what the DHCP server hands out."
    mark: {"an IP range for a DHCP pool": {utilized: info}}
```

```quiz
question: "A DHCP server's pool is recorded in NetBox as an IP range marked populated. Someone tries to create one address record inside it by hand. What happens?"
choices:
  - text: "NetBox refuses it: a populated range acts as though every address in it already exists"
    correct: true
    why: "The pool belongs to the DHCP server. Populated keeps NetBox from offering or recording its addresses one by one."
  - text: "NetBox accepts it; a range is only a note"
    why: "That holds for a range without the populated flag. With it, individual address records inside are refused."
  - text: "NetBox accepts it and marks the range utilized"
    why: "Utilized is a separate flag you set; it makes the range count as full, and has nothing to do with this record."
```

## Summary

- An address that doesn't answer a ping may still be taken. Whether it is free is a question about the plan, and
  only a record can answer it.
- Private addresses are used without any registry, so the only record of which ones are taken is the
  organization's own.
- NetBox arranges aggregates, prefixes, ranges and addresses into a tree by itself, from the addresses. The
  order you create them in doesn't matter.
- A container's utilization counts the space its child prefixes cover. Any other prefix counts the addresses
  and ranges inside it.
- NetBox refuses duplicate prefixes and addresses in the global table by default. A VRF allows them until its
  enforce unique flag is switched on.
- A /31 gives a point-to-point link exactly the two addresses it needs, where a /30 spends four.
- One POST to a prefix's available-prefixes or available-ips endpoint finds the next free block or address and
  records it, under a lock. Reading the free list and creating the object in two requests leaves a gap for
  another client.
- Taking the next free one is not idempotent. In Ansible, use state present with the interface named; state new
  takes another address on every run.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Prefix | a block of addresses written as an address and a length | Concepts for this lesson |
| Aggregate | a prefix that is the root of an addressing hierarchy, usually an organization's whole block | The tree NetBox builds |
| Container | a prefix whose status says that it exists only to hold smaller prefixes | Status, and how full a prefix is |
| Child prefix | a prefix inside a bigger one | Concepts for this lesson |
| Utilization | how full a prefix is, as a percentage | Status, and how full a prefix is |
| VRF | essentially an independent routing table; two VRFs can reuse the same addresses | Duplicates: when NetBox says no |
| Global table | where NetBox puts an object that belongs to no VRF | Duplicates: when NetBox says no |
| Allocation | taking a free prefix or address and recording it as used, in one step | Asking for the next free one |
| Advisory lock | a PostgreSQL lock that lets one allocation request at a time find and take free space | Two clients at once |
| Idempotent | sending a request several times has the same effect as sending it once | Two clients at once |
| IP range | a run of addresses from a start to an end, such as a DHCP pool | IP ranges: space handed to someone else |
| Populated range | a range NetBox treats as if every address in it already existed | IP ranges: space handed to someone else |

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

- Y. Rekhter, B. Moskowitz, D. Karrenberg, G. J. de Groot, E. Lear, ["RFC 1918: Address Allocation for Private Internets"](https://www.rfc-editor.org/rfc/rfc1918.html), February 1996: concern that globally unique space will be exhausted (§2); the three blocks, used "without any coordination with IANA or an Internet registry" (§3); renumbering when private internets merge (§4); choose sub-blocks randomly (§5) (why nobody else keeps the record, Introduction).
- ["RFC 6598: IANA-Reserved IPv4 Prefix for Shared Address Space"](https://www.rfc-editor.org/rfc/rfc6598.html), April 2012, BCP 153: 100.64.0.0/10 for links between CGN devices and CPE (§1, §7); why RFC 1918 space "causes operational issues" there (§1, §3); not forwarded or announced across provider boundaries, problems for other uses (§4, §6) (Going deeper: 100.64.0.0/10).
- V. Fuller, T. Li, ["RFC 4632: Classless Inter-domain Routing (CIDR)"](https://www.rfc-editor.org/rfc/rfc4632.html), August 2006, BCP 122: Class B exhaustion and routing-table growth, Class C "too small" and Class B "too large" (§2); prefix notation, power-of-two bit-aligned blocks, /8 as legacy Class A (§3.1); aggregation and the 10.24.0.0/13 example (§4.1, §6.1); prefix lengths carried in routing protocols (§5); obsoletes RFC 1519 of September 1993 (Going deeper: from classes to CIDR; the free list).
- [NetBox documentation: IP Address Management](https://netboxlabs.com/docs/netbox/features/ipam/): aggregates, prefixes, IP ranges and IP addresses as quoted; "IP objects in NetBox never need to be manually assigned to the parent objects"; utilization for containers (child prefixes) and other prefixes (addresses and ranges); duplicates per VRF (the tree NetBox builds, duplicates).
- [NetBox documentation: Planning Your Move](https://netboxlabs.com/docs/netbox/getting-started/planning/): "operators may be just using any (presumed) available IP from a subnet without ever recording its usage" (why IPAM has to be one place).
- [NetBox documentation: Prefixes](https://netboxlabs.com/docs/netbox/models/ipam/prefix/): no host bits; the container status; is a pool and the network and broadcast addresses; mark utilized; scope; VLAN (status, a point-to-point link).
- [NetBox documentation: IP addresses](https://netboxlabs.com/docs/netbox/models/ipam/ipaddress/): a host address and its mask, assigned to interfaces; the global table; the roles, including anycast and VIP; shared virtual addresses assigned to groups rather than interfaces (the tree, duplicates, Going deeper: the addresses that are allowed to repeat).
- [NetBox documentation: IP ranges](https://netboxlabs.com/docs/netbox/models/ipam/iprange/): populated ranges treated "as though every IP address within it has been created", no individual addresses inside them, marked utilized, the DHCP example (IP ranges).
- [NetBox documentation: VRFs](https://netboxlabs.com/docs/netbox/models/ipam/vrf/): "essentially an independent routing table"; duplicates permitted by default, the enforce unique flag (duplicates).
- [NetBox documentation: Miscellaneous parameters](https://netboxlabs.com/docs/netbox/configuration/miscellaneous/): `ENFORCE_GLOBAL_UNIQUE`, default `True`, prevents duplicate prefixes and addresses in the global table (duplicates).
- [NetBox source: ipam/choices.py](https://github.com/netbox-community/netbox/blob/main/netbox/ipam/choices.py): prefix status choices and their descriptions (status).
- [NetBox source: ipam/models/ip.py](https://github.com/netbox-community/netbox/blob/main/netbox/ipam/models/ip.py): pools and IPv4 /31 and /32 (IPv6 /127 and /128) fully usable; container utilization from child prefixes; `get_utilization()` with mark utilized, utilized ranges and the usable-address denominator; parents and children by `net_contains` and `net_contained` per VRF, cached depth and children; duplicate checks with the role exemption; network-ID and broadcast checks on assigned addresses; populated-range refusal (a point-to-point link, status, and the Going deeper folds on utilization, the tree and repeated addresses).
- [NetBox source: ipam/api/views.py](https://github.com/netbox-community/netbox/blob/main/netbox/ipam/api/views.py): the advisory lock taken for available prefixes and available IPs, and for prefix creation; a list of requests in one POST; HTTP 409 "Insufficient resources are available to satisfy the request"; the parent's VRF for allocated prefixes (two clients at once; Going deeper: the free list).
- [NetBox v3.3 release notes](https://netboxlabs.com/docs/netbox/release-notes/version-3.3/): #10282 "Enforce advisory locks when allocating available IP addresses to prevent race conditions" (two clients at once).
- [NetBox v3.5 release notes](https://netboxlabs.com/docs/netbox/release-notes/version-3.5/): #12687 "Allow the assignment of all /31 IP addresses to interfaces" (a point-to-point link).
- [NetBox v4.5 release notes](https://netboxlabs.com/docs/netbox/release-notes/version-4.5/): #21144 a prefix length for IP addresses from the available-ips endpoint (asking for the next free one).
- [RFC 3021: Using 31-Bit Prefixes on IPv4 Point-to-Point Links](https://www.rfc-editor.org/rfc/rfc3021.html), December 2000: four addresses per link before, two after, 1000 addresses saved on 500 links (§1); network and broadcast addresses historically (§2.1); no directed broadcast, limited broadcast 255.255.255.255 used (§2.2); both addresses are hosts (§3.3); a link where only one end supports /31 "may not operate correctly" (§5) (a point-to-point link; Going deeper: why a /31 was off limits).
- [RFC 6164: Using 127-Bit IPv6 Prefixes on Inter-Router Links](https://www.rfc-editor.org/rfc/rfc6164.html), April 2011: the earlier advice against /127 and the Subnet-Router anycast conflict (§4); ping-pong and neighbor cache exhaustion (§5.1, §5.2); routers MUST support /127 on inter-router links (§6) (Going deeper: why a /31 was off limits).
- [RFC 4291: IP Version 6 Addressing Architecture](https://www.rfc-editor.org/rfc/rfc4291.html): "There are no broadcast addresses in IPv6" (§2); the Subnet-Router anycast address, delivered to one router on the subnet (§2.6.1) (Going deeper: why a /31 was off limits).
- [NetBox documentation: RIRs](https://netboxlabs.com/docs/netbox/models/ipam/rir/): the private flag, space set aside in RFCs 1918 and 6598, one RIR per authority (Going deeper: 100.64.0.0/10).
- [NetBox documentation: Aggregates](https://netboxlabs.com/docs/netbox/models/ipam/aggregate/): aggregates "cannot overlap with one another", each assigned to an RIR (Going deeper: who is inside whom).
- [NetBox source: netbox/constants.py](https://github.com/netbox-community/netbox/blob/main/netbox/netbox/constants.py): `ADVISORY_LOCK_KEYS`, 100100 for available prefixes, 100200 for available IPs, the comment on keys "easily searchable in query logs" (Going deeper: what an advisory lock is).
- [NetBox source: ipam/constants.py](https://github.com/netbox-community/netbox/blob/main/netbox/ipam/constants.py): `IPADDRESS_ROLES_NONUNIQUE`, the roles "exempt from unique address enforcement" (Going deeper: the addresses that are allowed to repeat).
- [NetBox source: ipam/utils.py](https://github.com/netbox-community/netbox/blob/main/netbox/ipam/utils.py): `get_next_available_prefix`, first block in `iter_cidrs()` order big enough for the requested length (Going deeper: the free list).
- [NetBox source: ipam/fields.py](https://github.com/netbox-community/netbox/blob/main/netbox/ipam/fields.py): prefixes stored as PostgreSQL `cidr`, addresses as `inet` (Going deeper: who is inside whom).
- [PostgreSQL documentation: Explicit Locking, Advisory Locks](https://www.postgresql.org/docs/current/explicit-locking.html): "locks that have application-defined meanings", not enforced by the system, session-level locks held until released or the session ends (Going deeper: what an advisory lock is).
- [PostgreSQL documentation: System Administration Functions, advisory lock functions](https://www.postgresql.org/docs/current/functions-admin.html): `pg_advisory_lock` waits, `pg_advisory_unlock` releases, `pg_try_advisory_lock` does not wait (Going deeper: what an advisory lock is).
- [pynetbox: IPAM](https://netboxlabs.com/docs/sdks/pynetbox/ipam/): `available_ips.list()` and `.create()`, `available_prefixes.create()` with the required `prefix_length`, addresses shown with the prefix's mask (asking for the next free one).
- [netbox.netbox.netbox_prefix](https://docs.ansible.com/projects/ansible/latest/collections/netbox/netbox/netbox_prefix_module.html) (collection 3.24.0): `first_available`, `parent`, `prefix_length`, the 10.156.0.0/19 example (Ansible).
- [netbox.netbox.netbox_ip_address](https://docs.ansible.com/projects/ansible/latest/collections/netbox/netbox/netbox_ip_address_module.html) (collection 3.24.0): `state` present, new and absent as quoted; `prefix` for the next available address (Ansible).
- [netbox.netbox source: module_utils/netbox_ipam.py](https://github.com/netbox-community/ansible_modules/blob/devel/plugins/module_utils/netbox_ipam.py): with a `prefix` and `state: present`, an interface is required and an address in that prefix on that interface is looked for before allocating (Ansible).
- [e-breuninger/netbox provider: netbox_available_prefix](https://github.com/e-breuninger/terraform-provider-netbox/blob/master/docs/resources/available_prefix.md) and [netbox_available_ip_address](https://github.com/e-breuninger/terraform-provider-netbox/blob/master/docs/resources/available_ip_address.md): next free child prefix or address; an ordinary object after creation (OpenTofu).
- S. Cheshire, ["RFC 5227: IPv4 Address Conflict Detection"](https://www.rfc-editor.org/rfc/rfc5227.html), July 2008: two hosts with one address "an annoying and hard-to-diagnose problem", the ARP Probe and its question (§1, §1.1); probing before use (§2.1) (why IPAM has to be one place, Introduction).
- R. Housley, J. Curran, G. Huston, D. Conrad, ["RFC 7020: The Internet Numbers Registry System"](https://www.rfc-editor.org/rfc/rfc7020.html), August 2013: registration accuracy and uniqueness (§2); IANA, RIRs and local registries (§3) (why nobody else keeps the record).
- V. Fuller, T. Li, J. Yu, K. Varadhan, ["RFC 1519: Classless Inter-Domain Routing (CIDR): an Address Assignment and Aggregation Strategy"](https://www.rfc-editor.org/rfc/rfc1519.html), September 1993: the first CIDR specification and its authors (Going deeper: from classes to CIDR).
- S. Knight et al., ["RFC 2338: Virtual Router Redundancy Protocol"](https://www.rfc-editor.org/rfc/rfc2338.html), April 1998: the single point of failure in a static default route (§1); carried forward by [RFC 9568](https://www.rfc-editor.org/rfc/rfc9568.html), April 2024 (Going deeper: the addresses that are allowed to repeat).
- T. Li, B. Cole, P. Morton, D. Li, ["RFC 2281: Cisco Hot Standby Router Protocol (HSRP)"](https://www.rfc-editor.org/rfc/rfc2281.html), March 1998: a vendor protocol for the same job as VRRP (Going deeper: the addresses that are allowed to repeat).
- C. Partridge, T. Mendez, W. Milliken, ["RFC 1546: Host Anycasting Service"](https://www.rfc-editor.org/rfc/rfc1546.html), November 1993: the motivation for anycast (Going deeper: the addresses that are allowed to repeat).
- R. Fielding, M. Nottingham, J. Reschke (eds.), ["RFC 9110: HTTP Semantics"](https://www.rfc-editor.org/rfc/rfc9110.html), June 2022: idempotent methods (§9.2.2) (two clients at once).
