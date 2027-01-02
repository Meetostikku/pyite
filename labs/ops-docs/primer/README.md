# Documents that operations runs on, and where they come from

## Introduction

**What IT operations is.** A network is run by people as well as by protocols. Information technology (IT)
operations is that daily work: changing the network safely, answering a page at night, leading the
response to an incident and learning from it afterward. Every one of those jobs starts by reading. What is
there? Who owns it? What depends on it? What are the agreed steps? This module is about the written
answers, the documentation that operations runs on, and it is the first module of the IT operations area.

**The problem it solves.** Documentation goes wrong quietly. A diagram drawn by hand is a second copy of
the cabling, and copies fall behind the first time nobody has time to update them, yet an old page looks
just as official as a right one. So this module keeps one reference, NetBox, generates the diagram, the
tables and the service pages from it, and checks that reference against what the running network reports
about itself.

**Where it came from: operations as engineering.** Google's Site Reliability Engineering (SRE) book opens
with the older model. Companies have historically run complex computing systems with systems
administrators, who assemble a service from existing parts and then respond to events and updates as they
occur. Its cost is plain: a team that relies on manual intervention for change management and event
handling grows with the load the system generates ([Google SRE book,
Introduction](https://sre.google/sre-book/introduction/)).

The introduction to that book is by Benjamin
Treynor Sloss, Vice President, Google Engineering, and the founder of Google SRE. He writes that when
he "joined Google in 2003 and was tasked with running a 'Production Team' of seven engineers", his whole
career had been software engineering, so he ran the group the way he would want to work in it, and that
group "has since matured to become Google's present-day SRE team". His short definition: SRE is "what
happens when you ask a software engineer to design an operations team" ([Google SRE book,
Introduction](https://sre.google/sre-book/introduction/)). The book's figures on playbooks and outages,
in "Why operations runs on documents", come out of that team's history.

**Where it came from: the ideas this module uses.** Three more pieces have their own origins.

- **Diátaxis**, the framework this lesson uses to sort documents into four kinds, is one person's work:
  "Diátaxis is the work of Daniele Procida", who first presented some of its ideas "while working at
  Divio between 2014-2021". Its original context "was limited to software product documentation"; a 2021
  Fellowship of the Software Sustainability Institute took it into scientific research, and he has since
  applied it to "internal corporate documentation", which is where an operations team's runbooks and
  diagrams sit ([Diátaxis, Colophon](https://diataxis.fr/colophon/)).
- **NetBox.** Jeremy Stretch, its lead maintainer, first wrote it "while he was working as a network
  engineer at DigitalOcean in 2015 as part of an effort to automate their network provisioning", and
  DigitalOcean released it as open source in June 2016 ([NetBox documentation, Introduction: Origin
  Story](https://netboxlabs.com/docs/netbox/introduction/)).
- **Docs as code at Google.** Write the Docs records that Riona MacNamara described how adopting docs as
  code "completely transformed how Google does documentation" ([Write the Docs, Docs as
  Code](https://www.writethedocs.org/guide/docs-as-code/)).

**Where it's used today.** Diátaxis says its principles "have been adopted successfully in hundreds of
documentation projects", and its home page quotes teams that used it to reorganize Gatsby's open-source
documentation and to redesign Cloudflare's developer documentation ([Diátaxis](https://diataxis.fr/)).
NetBox's own README calls it "the go-to solution for modeling and documenting network infrastructure for
thousands of organizations worldwide" ([NetBox README](https://github.com/netbox-community/netbox/blob/main/README.md)).

**Where this lesson fits.** This reading opens `ops-docs`, and with it the IT operations area: after it
come `ops-runbooks`, `ops-change`, `ops-oncall`, `ops-incident` and `ops-postmortem`, each reading the
documents this module publishes. Inside the module, `docs-reading-discovery` explains what the running
network says about itself; the `docs-asbuilt` series (`docs-asbuilt-tour`, `-discover`, `-reconcile`,
`-generate`, `-pipeline`) does the work on a real network; `docs-troubleshooting` ends it with tickets.
This lesson has nothing to run: it sets out what the documents must hold and where each comes from.

## Before you start

This module builds on NetBox and Git lessons from the Automation area, and doesn't teach them again:

- `sot-primer`: what NetBox is, intended and actual state, the REST API and tokens, and which side to fix
  when NetBox and a router disagree.
- `sot-reading-ipam`: prefixes and addresses in NetBox; the IP plan in this module is read from there.
- `sot-nb-model` and the rest of the `sot-nb` series: entering devices, interfaces and cables into NetBox
  and loading them as code.
- `gitops-primer`: a change as a reviewed diff in Git. Documentation in this module is kept the same way.
- `switching-reading-lacp-lldp`: the Link Layer Discovery Protocol (LLDP). The next lesson,
  `docs-reading-discovery`, uses it as a documentation source.
- The Automation area's primer on continuous integration and continuous delivery (CI/CD): what a pipeline, a job
  and a red run are. The documents here are rebuilt by one.

You should also know, in outline, what the routing protocols Open Shortest Path First (OSPF) and the Border Gateway
Protocol (BGP) do. The network in this module runs both, but the lesson doesn't configure them.

Good background, not required: `soc-reading-asset-inventory`, which asks the same "what do we have?"
question from the security side.

## The big picture

It is 2 a.m. and jo, who is on call, gets a page: customers can't reach the shop from one provider. Before
jo types a single command, jo needs answers that no router will give: which routers carry the shop, who
owns the shop and should be told, what else breaks if a router is taken out, and what the agreed steps
for taking it out are. If those answers are in jo's head, the shop depends on jo being awake. If they are
written down, anyone on the rotation can act.

This module is about those written answers: what they must hold, which kind of document each one is, and
how to keep them true. The trick is that most of them are not written by hand at all. They are generated
from NetBox, the source of truth you met in `sot-primer`, and checked against what the running network
reports about itself. This reading lesson has nothing to run; the `docs-asbuilt` labs that follow put the
whole network, NetBox and a Git server in your lab.

```show
title: "What jo needs before the first command"
text: "A page at 2 a.m., and the documents jo reads to act on it."
simplifies: "Four questions out of many; who sends the page (Alertmanager, the pager) is ops-oncall's subject."
scene:
  type: ladder
  parties: [{jo: "jo, on call"}, {nb: NetBox docs}, {rb: runbook}, {priya: "priya, shop owner"}]
simulate:
  - caption: "The page says the shop is down for one provider's customers. jo first asks which routers carry the shop."
    send: [{from: jo, to: nb, label: "which routers carry the shop?"}]
  - caption: "The generated diagram and the shop's service page answer: web1 and web2, behind core1, core2, edge1 and edge2."
    send: [{from: nb, to: jo, label: "web1, web2; cores; edges", color: "#2b8a3e"}]
  - caption: "The service page also names the shop's owner, so jo knows who to tell."
    send: [{from: nb, to: jo, label: "owner: priya", color: "#2b8a3e"}]
    mark: {priya: {text: "owner", tone: info}}
  - caption: "To take a router out of service safely, jo follows the written steps instead of improvising them."
    send: [{from: jo, to: rb, label: "how do I drain edge1?"}, {from: rb, to: jo, label: "steps 1 to 6", color: "#2b8a3e"}]
  - caption: "jo tells priya what is happening. Every answer came from a document that was right before the page arrived."
    send: [{from: jo, to: priya, label: "shop degraded, working on it"}]
```

```mermaid
flowchart TD
  P["docs-primer<br/>(this lesson)"] --> D["docs-reading-discovery<br/>what the network says about itself"]
  D --> T["docs-asbuilt-tour<br/>NetBox as documentation"]
  T --> C["docs-asbuilt-discover<br/>collect discovery"]
  C --> R["docs-asbuilt-reconcile<br/>find and fix differences"]
  R --> G["docs-asbuilt-generate<br/>diagram, IP plan, service pages"]
  G --> L["docs-asbuilt-pipeline<br/>docs rebuilt on every change"]
  L --> X["docs-troubleshooting<br/>tickets"]
```

## Concepts for this lesson

- **Operations.** The daily work of keeping a running service running: changes, monitoring, answering
  pages, handling incidents and learning from them.
- **Runbook.** Written steps for one operational task, such as draining a router before maintenance.
  Google's Site Reliability Engineering book calls these *playbooks*.
- **Reference documentation.** A description of what exists, to look things up in: a diagram, an IP
  plan, a device list.
- **Service.** In NetBox, an application that runs on a device and listens on a protocol and port, such
  as the shop's web server on TCP port 80. NetBox's menu calls these Application Services.
- **Dependency.** Something a service needs in order to work. The shop depends on the routers between it
  and its customers.
- **Contact.** In NetBox, a person or team recorded against an object (a device, a site, a service),
  with a role such as "owner" or "on call".
- **Docs as code.** Writing and keeping documentation with the same tools as code: plain text, version
  control, review and automated checks.
- **Generated document.** A document that a program writes from data, such as a diagram drawn from
  NetBox's cables, instead of one a person draws.
- **Discovery.** Asking the running network what is there: which devices, links and addresses. The next
  lesson is about it.
- **Reconcile.** Comparing NetBox with what discovery found, and listing every difference for a person to
  settle.

## Copperleaf Outfitters: the network of this area

Every module of the IT operations area works on the same small company, so what you document here is what
you change, page about and repair later. **Copperleaf Outfitters** is a fictional online shop. It has two
sites, and each site has an Internet edge router, a core router and a shop server. Its public Autonomous
System (AS) number is 64500.

| Node | What it is |
|---|---|
| `edge1`, `edge2` | the Internet edges: external BGP (eBGP) to the two providers, internal BGP (iBGP) to each other |
| `isp1`, `isp2` | the two providers (AS 64511 and AS 64512), with customer networks behind them |
| `core1`, `core2` | the site cores, running Open Shortest Path First (OSPF) area 0 with the edges |
| `web1`, `web2` | the shop: a web server at each site, each answering on its own address |
| `cust1`, `cust2` | "the customers": hosts behind each provider that keep loading the shop |
| `ctl` | your workstation |
| `git` | Gitea: the `netops/network` repository, the `netops/docs` repository and the issue tracker |
| `netbox` | NetBox, holding the whole network: devices, cables, addresses, services, owners |
| `mon` | monitoring (used from `ops-oncall` on) |

The routers and servers are joined by data links; Copperleaf's own nodes (not the providers) also sit on a separate operations network
(192.168.0.0/24) that carries logins and monitoring, not shop traffic.

```mermaid
flowchart TD
  c1["cust1"] --- i1["isp1"]
  c2["cust2"] --- i2["isp2"]
  i1 --- e1["edge1"]
  i2 --- e2["edge2"]
  i1 --- i2
  e1 --- e2
  e1 --- k1["core1"]
  e2 --- k2["core2"]
  k1 --- k2
  k1 --- w1["web1"]
  k2 --- w2["web2"]
```

Four colleagues have accounts in the lab's Gitea, and scripted versions of them comment, review and reply
at points each lab defines. They are invented and go by first names only.

```show
title: "Who's who at Copperleaf"
text: "The people of this area, and the part of the network each one cares about."
simplifies: "Four colleagues and the roles this module uses; their Gitea accounts and bots come in the labs."
scene: {type: table}
tables:
  people:
    columns: [name, role, cares about]
    rows:
      - [sam, network engineer, "edge1, edge2, core1, core2"]
      - [priya, service owner, "the shop: web1, web2"]
      - [jo, on-call partner, whatever pages tonight]
      - [lee, manager, "approvals, priorities"]
simulate:
  - caption: "sam builds and changes the network. When a document says the network is wrong, sam fixes the router."
    mark: {people: {sam: info}}
  - caption: "priya owns the shop. She is the one to tell when it is down and to ask before it is touched."
    mark: {people: {priya: ok}}
  - caption: "jo shares the on-call rotation with you. Whoever holds the pager reads the documents first."
    mark: {people: {jo: warn}}
  - caption: "lee sets priorities and approves the risky changes. Every one of them reads the same documents."
    mark: {people: {lee: muted}}
```

## Why operations runs on documents

Operations is mostly reading before doing. A change starts with "what does this touch?"; a page at night
starts with "what is this, and who owns it?"; an incident starts with "what is affected?"; a postmortem
starts with "what happened, in order?". Each question is answered by a document, or by someone's memory.

Google's Site Reliability Engineering (SRE) book puts numbers on two of these. First, writing down the
best practices ahead of time in a playbook "produces roughly a 3x improvement" in Mean Time To Repair
(MTTR), compared with working it out during the outage. Second, "roughly 70% of outages are due to
changes in a live system". So the two documents operations reaches for most are the steps for a task and
an accurate picture of what a change will touch.

Those figures come out of one company's operations history (the Introduction says whose). The
introduction they come from also names the limit of a playbook: "no playbook, no matter how comprehensive it may be, is a
substitute for smart engineers able to think on the fly" ([Google SRE book,
Introduction](https://sre.google/sre-book/introduction/)). Written steps make the common case quick. They
don't replace someone who understands the network when the steps run out.

The same book makes writing part of the response itself. During an incident, "the incident commander's
most important responsibility is to keep a living incident document". Afterward, a postmortem is "a
written record of an incident, its impact, the actions taken to mitigate or resolve it, the root
cause(s), and the follow-up actions". Documents are not paperwork around operations: they are how one
person's knowledge reaches the next person at 2 a.m.

```show
title: "Every task opens a document first"
text: "Four operations tasks, the question each starts with, and the document that answers it."
simplifies: "One question per task; each task module of this area adds its own documents."
scene:
  type: lanes
  lanes: [{q: first question}, {doc: answered by}]
  slots: [{chg: a change}, {page: a page}, {inc: an incident}, {pm: a postmortem}]
simulate:
  - caption: "A change: what does it touch, and who must agree? The diagram and the service dependencies answer."
    pins: {now: chg}
    mark: {q.chg: {text: "what does it touch?", tone: info}, doc.chg: {text: "diagram, dependencies", tone: ok}}
  - caption: "A page: what is this and who owns it? The device list and the contacts answer, then the runbook says what to do."
    pins: {now: page}
    mark: {q.page: {text: "what is it? who owns it?", tone: info}, doc.page: {text: "contacts, runbook", tone: ok}}
  - caption: "An incident: what is affected? The service pages answer, and the commander keeps a living incident document."
    pins: {now: inc}
    mark: {q.inc: {text: "what is affected?", tone: info}, doc.inc: {text: "service pages", tone: ok}}
  - caption: "A postmortem: what happened, in order? It reads the incident document and writes its own record, with actions."
    pins: {now: pm}
    mark: {q.pm: {text: "what happened, in order?", tone: info}, doc.pm: {text: "the incident record", tone: ok}}
```

```quiz
question: "jo knows Copperleaf's network by heart and never needs the diagram. Why does the team still keep one?"
choices:
  - text: "So that the next person on call, who isn't jo, can answer the same questions at 2 a.m."
    correct: true
    why: "A document lets one person's knowledge reach the next person without them being awake. The SRE book's playbook figure is about exactly that: steps worked out ahead are faster than steps worked out during the outage."
  - text: "Because a diagram is required for the routers to work"
    why: "Routers don't read diagrams. The network runs without documents; people working on it in a hurry don't."
  - text: "Because the diagram replaces the runbook"
    why: "They answer different questions: the diagram says what exists, the runbook says what to do. A page needs both."
```

## Four kinds of documentation

"Write some documentation" hides four different jobs. Diátaxis, a framework for technical documentation,
"identifies four distinct needs, and four corresponding forms of documentation". It sorts them on two
questions: does the reader want to *act* or to *know*, and are they *learning* or *working*?

- **A tutorial is a lesson.** "A tutorial is an experience that takes place under the guidance of a
  tutor." Its purpose "is not to help the user get something done, but to help them learn". A PYITE lab
  is a tutorial: a guided first change on a network you can't break.
- **A how-to guide gets a job done.** It is "directions that guide the reader through a problem or towards
  a result", and it "serves the work of the already-competent user". Diátaxis compares it to a recipe. A
  **runbook** is a how-to guide: drain edge1, check, do the work, put it back.
- **Reference describes what is.** "Reference guides are technical descriptions of the machinery", meant
  to be consulted, not read; Diátaxis says it "is like a map" and that its structure should mirror the
  product's. The **diagram**, the **IP plan** and the **device list** are reference.
- **Explanation says why.** It is "understanding-oriented", explains "design decisions" and "can and must
  consider alternatives". A **design note** ("why the shop runs at two sites with no shared address") is
  explanation.

The sorting matters because each kind fails when it tries to be another. A runbook that stops to explain
OSPF's design between steps is slow to follow at 2 a.m.; put the why in a design note and link it. A
diagram that someone redraws by hand drifts from the network the first time nobody has time to update it.

Diátaxis's own explanation of the danger is that neighboring kinds attract each other. It sees "a kind of
natural affinity between each of the different forms of documentation and its neighbours on the map, and
a natural tendency to blur the distinctions".

Once they blur, writing meant for one need turns up where
another is served, and "in the worst case there is a complete collapse of different forms into each
other, making it impossible to meet the needs served by either" ([Diátaxis, The map: Blur and
collapse](https://diataxis.fr/map/)). Kept apart, the four kinds give "clear expectations (to the reader) and guidance (to the author)".

```show
title: "Which kind is each Copperleaf document?"
text: "Five documents this area uses, sorted into Diátaxis's four kinds."
simplifies: "One document per row; a real team has many of each kind."
scene: {type: table}
tables:
  documents:
    columns: [document, kind, the reader wants to]
    rows:
      - [docs-asbuilt-tour (a lab), tutorial, learn by doing]
      - ["runbook: drain edge1", how-to guide, get a job done]
      - [network diagram, reference, look up what is]
      - [IP plan, reference, look up what is]
      - ["design note: two sites", explanation, understand why]
simulate:
  - caption: "A lab walks a newcomer through NetBox step by step, with a tutor. Its goal is learning, not finishing a task."
    mark: {documents: {docs-asbuilt-tour (a lab): info}}
  - caption: "The runbook is for someone who already knows the network and needs the steps, in order, now."
    mark: {documents: {"runbook: drain edge1": ok}}
  - caption: "The diagram and the IP plan are consulted, not read: like a map, they mirror what exists."
    mark: {documents: {network diagram: ok, IP plan: ok}}
  - caption: "The design note says why Copperleaf chose two sites, and which alternatives it turned down."
    mark: {documents: {"design note: two sites": info}}
```

```quiz
question: "A new runbook for draining edge1 has two paragraphs on how OSPF's max-metric works between step 2 and step 3. What would Diátaxis suggest?"
choices:
  - text: "Move the explanation into a design note or reading, and link it from the runbook"
    correct: true
    why: "A how-to guide serves a competent reader doing a job; explanation is a different need. Linking keeps the steps quick to follow and the why one click away."
  - text: "Keep it: more explanation always makes a runbook safer"
    why: "Mixing kinds makes each worse: the steps are harder to follow under pressure, and the explanation is hidden where nobody looks for it."
  - text: "Turn the runbook into reference by listing every OSPF setting"
    why: "A list of settings describes what is; it no longer tells the on-call engineer what to do next."
```

<details class="deeper"><summary>Going deeper: the Diátaxis compass, two questions for a page that feels wrong</summary>

Diátaxis gives a tool for the moment a page is hard to write or hard to use: the **compass**. "To use the
compass, just two questions need to be asked": *direction or description?* and *development or
application of skill?* The answers place the page:

| | development of skill (learning) | application of skill (working) |
|---|---|---|
| **directs action** | tutorial | how-to guide |
| **describes what is** | explanation | reference |

Diátaxis says the compass is most useful when you think you are doing one thing but are "troubled by a
sense of doubt, or by some difficulty in the work".

That is how a Copperleaf runbook usually goes wrong.
It starts as six steps to drain edge1 (directs action, applying skill: a how-to guide). Then someone adds
a table of every BGP neighbor's address "for reference", and a paragraph on why the edges run iBGP. Each
addition is fine on its own, but the page now answers three compass questions at once, and at 2 a.m. the
reader has to skip two of them to find step 4.

Run the compass on each paragraph, not only on the page.

The neighbor table describes what is, for
someone working: reference, so it belongs on the generated device page, and the runbook links to it. The
iBGP paragraph describes what is, for someone learning: explanation, so it belongs in a design note. What
stays in the runbook is what directs action. The same two questions tell you why a PYITE lab is not a
runbook, even though both have numbered steps: a lab is for development of skill, with a tutor and a
network you can break; a runbook is for application, on the network you must not.

</details>

## What every network's documents must hold

Strip any network's documentation to the essentials and five things are left. Each answers a question
that comes up in the tasks above:

| Document | The question it answers | Kept in NetBox as |
|---|---|---|
| diagram | what is connected to what? | cables between interfaces |
| IP plan | which address is where, and what is free? | prefixes and IP addresses |
| device list | what do we run, where, and in what state? | devices, with site, role and status |
| services | what does the business run on it, and what does each depend on? | services, with a dependency field |
| contacts | who owns it, and who do we call? | contacts, assigned with a role |

The National Institute of Standards and Technology (NIST) Cybersecurity Framework (CSF) 2.0 lists the
same things as outcomes from the security side: inventories of hardware (ID.AM-01), inventories of
"software, services, and systems" (ID.AM-02), and "representations of the organization's authorized
network communication" (ID.AM-03), which is what a diagram is.

The last two rows are what `sot-nb` didn't use. A NetBox **service** "represents a layer seven
application available on a device or virtual machine": the shop's web server on web1 is one.

NetBox has
no built-in "depends on" field, so this module adds a **custom field**, which is how NetBox stores an
attribute its model lacks. Its type is *multiple objects*: "one or more NetBox objects" of a chosen kind,
here devices. A **contact** "should represent an individual or permanent point of contact", and "a contact
role defines the relationship of a contact to an assigned object", so priya can be the shop's *owner*.

```show
title: "The five essentials, as NetBox records them"
text: "For the shop on web1: the objects that answer each of the five questions."
simplifies: "One service and its owner, as the docs should record it: either core can carry web1's traffic to either edge, so all four routers are listed. docs-asbuilt-tour starts with this list incomplete."
scene:
  type: table
  from: "configs/copperleaf-netbox.yml; docs-asbuilt-tour solution/task1 (owner), task2 (depends_on)"
  refs: {ipam.services: {device: dcim.devices}}
tables:
  dcim.devices:
    columns: [name, role, site]
    rows:
      - [web1, Server, Harbor Street]
      - [core1, Core router, Harbor Street]
      - [edge1, Edge router, Harbor Street]
  ipam.services:
    columns: [name, device, port, depends_on, owner]
    rows:
      - [shop, web1, TCP 80, "core1, core2, edge1, edge2", priya]
simulate:
  - caption: "The device list: web1 is a Server at Harbor Street, Copperleaf's first site. core1 and edge1 are its routers there."
    mark: {dcim.devices: {web1: info}}
  - caption: "The service: the shop is HTTP on web1, port 80. The arrow is NetBox's own link from a service to its device."
    mark: {ipam.services: {shop: {device: info, port: info}}}
  - caption: "The custom field depends_on lists the devices the shop needs: both cores and both Internet edges."
    mark: {ipam.services: {shop: {depends_on: warn}}}
  - caption: "The contact: priya is assigned to the shop with the role owner, so every generated page names her."
    mark: {ipam.services: {shop: {owner: ok}}}
```

```quiz
question: "core2 needs a maintenance window. Which document tells you whether priya has to be asked first?"
choices:
  - text: "The services with their dependencies and owners: any service whose depends_on lists core2 names its owner"
    correct: true
    why: "Dependencies turn a device into the services it affects, and the owner contact turns a service into a person to ask."
  - text: "The IP plan: core2's addresses show what it carries"
    why: "Addresses say where things are, not which business service needs them or who owns that service."
  - text: "The device list: core2's status says who owns it"
    why: "A device's status is planned, active and so on; ownership is a contact assignment, and the shop is priya's, not core2."
```

<details class="deeper"><summary>Going deeper: the same five things in ITIL 4's words</summary>

IT service management frameworks describe the same list in their own words. ITIL 4 has a practice
called **service configuration management**. Its stated purpose is to make sure
that "accurate and reliable information about the configuration of services", and about the things that
support them (the *configuration items*), is available "when and where it is needed" (ITIL 4 practice
purposes, as listed on the itsm.tools site and in PeopleCert's course description).

Read that sentence against the table above and each part maps onto something this module builds:

- **"the configuration of services"** is the services row: the shop, on web1 and web2, on TCP port 80.
- **the things that support them** are the devices, interfaces, cables and addresses: the diagram, the IP
  plan and the device list.
- **how they relate** is the `depends_on` field and the cables. Without the relationships, a list of
  configuration items can't answer "what breaks if core2 goes down?", which is the question ITIL's
  practice exists for.
- **"accurate and reliable"** is the reconcile: NetBox checked against the network, every run.
- **"when and where it is needed"** is the generated pages, published where the on-call engineer reads,
  rather than a database only sam can query.

A tool that holds this information is often called a configuration management database. For a network,
NetBox plays that part. The words differ between ITIL, NIST's CSF and NetBox, but they describe
one idea: write down what exists and how it fits together, keep it true, and put it where people look.

</details>

## Dependencies outside your own network

The shop's `depends_on` lists Copperleaf's four routers. But a customer at cust1 reaches the shop through
isp1 first, and nobody at Copperleaf can log in to isp1, change it or look inside it. A dependency you
don't run is still a dependency. When isp1's network fails, the shop is down for isp1's customers just as
surely as if edge1 had failed. The difference is the fix: it is a phone call or a ticket to someone else,
not a command you type.

So the documents must say three things about every outside dependency: **what it is**, **the name its
owner knows it by**, and **who to call**. For a network provider, those are the **circuit**, the
**circuit ID** and the provider's **network operations center (NOC)**. The circuit ID matters more than it
looks. It is the first thing a provider's NOC asks for, because it is how their own records find your
line. "Our edge1 link to you is down" means nothing to them; "circuit CL-ISP1-0042 is down since 02:10"
opens their ticket.

Copperleaf's NetBox records this (`copperleaf-netbox.yml`), mostly with objects you already know:

- isp1's router is a device at a site called "isp1 (provider)", with the role Provider router and the
  description "not managed by Copperleaf".
- The cable from edge1 eth2 to isp1 eth1 carries the label "edge1-isp1 circuit", and its /31,
  100.64.1.0/31, is recorded as "isp1's addresses".
- isp1's device has a contact, "isp1 NOC", with the contact role Provider NOC: "the provider's network
  operations center, for circuit faults".
- The line itself is a NetBox **circuit** object, CL-ISP1-0042, which belongs to the provider isp1, ends at
  edge1 eth2 and names the same NOC contact.
- A journal entry on edge1, written by lee, holds the circuit ID, CL-ISP1-0042, and points at the contact.

isp2's side, with its circuit ISP2-MB-7731 to edge2, is recorded with the same kinds of objects, apart from a gap
or two that the tour lab has you look for. With two providers, an outage at isp1 leaves the shop
reachable for isp2's customers, but not for isp1's; the documents are what let the on-call engineer tell
the failing provider, quickly and in their own terms.

Not every outside dependency is a circuit. A domain name, a Transport Layer Security (TLS) certificate, a
payment service, a cloud account: each has an owner outside the company, an identifier the owner
understands (a domain, an account number, a contract) and a way to report a fault.

The rule is the same
for all of them. Record the dependency next to what depends on it, with the outside contact and the
identifier, so that the person paged at 2 a.m. doesn't have to search old email for an account number
while the shop is down.

```show
title: "isp1, as Copperleaf's NetBox records it"
text: "Everything the on-call engineer needs before calling isp1, and where each piece is kept."
simplifies: "isp1 only; isp2's circuit to edge2 has its own records. Phone numbers are left out."
scene:
  type: table
  from: "docs-asbuilt configs/copperleaf-netbox.yml (isp1, edge1: cable, prefix, contact, circuit, journal)"
tables:
  isp1:
    columns: [what, value, kept in NetBox as]
    rows:
      - [whose network, "isp1 (provider)", site]
      - [the far end, "isp1, Provider router", device]
      - [the link, "edge1 eth2 – isp1 eth1", "cable, label edge1-isp1 circuit"]
      - [its addresses, 100.64.1.0/31, "prefix: isp1's addresses"]
      - [who to call, "isp1 NOC, noc@isp1.example", "contact, role Provider NOC"]
      - [their name for it, CL-ISP1-0042, "circuit ID; also in the journal"]
simulate:
  - caption: "The site and the device say this part of the diagram is someone else's network: shown, but not managed by Copperleaf."
    mark: {isp1: {whose network: muted, the far end: muted}}
  - caption: "The cable and the prefix place the circuit: edge1's eth2, and a /31 whose addresses isp1 assigned."
    mark: {isp1: {the link: info, its addresses: info}}
  - caption: "The contact with the role Provider NOC says who takes circuit faults, so nobody has to search for it during an outage."
    mark: {isp1: {who to call: ok}}
  - caption: "The circuit ID is the provider's own name for the line. Without it, their NOC can't find your circuit in their records."
    mark: {isp1: {their name for it: warn}}
```

<details class="deeper"><summary>Going deeper: NetBox's circuit and provider objects</summary>

A cable record says that a link exists. What the company buys from a provider has fields of its own, and
NetBox has a whole section for them, **Circuits**. Copperleaf's two circuits are recorded there, and the
tour lab reads them in its Part 5.

A **provider** is "any entity which provides some form of connectivity", with a name, a slug and,
optionally, its AS numbers. A **circuit** "represents a physical point-to-point data connection" and
belongs to one provider. Its fields hold what this section asked for:

- **circuit ID**: "An identifier for this circuit", unique within its provider (two providers may use the
  same ID);
- **circuit type**: user-defined, such as internet access or MPLS/VPN;
- **status**: by default Planned, Provisioning, Active, Offline, Deprovisioning or Decommissioned;
- **commit rate**: "The committed rate (throughput) of the circuit, in kilobits per second".

The status list is worth noticing. A circuit has a life before and after it carries traffic: ordered,
being installed, live, being given back.

Each state answers a different operations question. A circuit
in Provisioning is one you shouldn't page about yet; one in Deprovisioning is one a change must not depend
on.

The commit rate answers a capacity question that no cable can: how much the provider promised to
carry. Because the circuits are objects, the generator can write a circuits page with the provider, the ID,
the NOC contact and the commit rate in one table, and the engineer doesn't have to join a cable label and
a journal entry by hand.

</details>

```quiz
question: "At 02:10 customers behind isp1 can't reach the shop, and edge1's BGP session to isp1 is down. What do you need before you call isp1?"
choices:
  - text: "The circuit ID and isp1's NOC contact, both recorded in NetBox on the circuit that ends at edge1"
    correct: true
    why: "The NOC finds your line by its circuit ID, and the Provider NOC contact says where to call. Both are recorded before the outage, so nobody searches for them during it."
  - text: "isp1's router configuration, so you can tell them what to fix"
    why: "You can't log in to isp1 and don't hold its configuration. Your documents describe your side and how to reach theirs."
  - text: "Nothing: wait for isp1 to notice, since it's their network"
    why: "The shop is down for their customers now. A report with the circuit ID starts their fix; waiting relies on them noticing."
```

## NetBox as the reference, everything else generated

If the diagram is drawn by hand, the IP plan typed in a wiki and the service list kept in a spreadsheet,
then each is a separate copy of the truth, and `sot-primer` showed what happens with copies: they
disagree, and nobody knows which to believe. This module keeps **one** reference, NetBox, and generates
the other reference documents from it:

- the **diagram**, drawn from NetBox's cables (each joins an A end and a B end) with Graphviz, a drawing
  tool that turns a text description into Scalable Vector Graphics (SVG);
- the **IP plan** and the **device list**, with a contacts page and a circuits page beside them, written
  out as Markdown tables;
- one **service page** per service, with its owner and its dependency tree.

Only the documents a person must think through stay hand-written: runbooks (how-to guides) and design
notes (explanation). They link to the generated pages rather than repeat their facts, so a renamed
interface changes in one place.

Why NetBox, and why it is the reference while the routers are only the check, comes from how NetBox was
built: it began as part of one company's effort to automate its network provisioning. Its design tenets say
what it is for. It "intends to represent the desired state of a network versus its operational state", data
should be "vetted by a human", and NetBox can then feed monitoring and provisioning "with a high degree of
confidence" ([NetBox documentation, Introduction](https://netboxlabs.com/docs/netbox/introduction/)).

That is the split this module uses. NetBox says what should be; discovery says what is; a person decides
when they differ.

NetBox also records *why* the data changed. Its change log keeps "a serialized copy of that object taken
both before and after the change", with the time and the user. Since NetBox v4.4.0 a write can carry a
`changelog_message`, which "will be recorded on the resulting changelog records", so a fix can name its
ticket.

A **journal** entry is different: a human note about an object "for historical context", which
persists for the object's life. Change records don't: NetBox keeps them for `CHANGELOG_RETENTION` days,
90 by default, and "Set this to `0` to retain changes in the database indefinitely" (NetBox configuration
documentation).

<details class="deeper"><summary>Going deeper: what 90 days of change log means for a reconcile</summary>

`CHANGELOG_RETENTION` is "The number of days to retain logged changes (object creations, updates, and
deletions)". With the default of 90, a cable moved in NetBox in January has no change record left by May.
The cable itself is fine; only the evidence of who changed it, when and why is gone.

That matters for the question `docs-reading-discovery` asks of every difference: is the record wrong, or
the network? The answer comes from history, and NetBox's change log is only the last three months of it.
So Copperleaf keeps the reasons that must outlive that window somewhere else as well:

- **the journal**, which lasts as long as the object: core1's entries say that eth5's optic logged errors
  and that CHG-0931 moved the core1-core2 link to eth3;
- **the ticket** in the tracker, which the `changelog_message` names, and which lives in Gitea;
- **Git history** of `netops/network` and `netops/docs`, which keeps every commit unless someone rewrites
  it.

Setting the retention to 0 keeps everything, but NetBox's documentation adds that "it is recommended to
periodically delete old entries" if you do: the table grows with every write, and a script that updates
hundreds of objects a night writes hundreds of records. A team picks the window it needs, and writes the
reasons it must keep for longer where they last.

</details>

```show
title: "One reference, generated documents around it"
text: "What is generated from NetBox, and what people still write."
simplifies: "File names are this module's; contacts.md and circuits.md are left out. The generator and its output are docs-asbuilt-generate's."
scene:
  type: tree
  layout: outline
  nodes:
    - {id: nb, label: "NetBox (the reference)"}
    - {id: gen, label: generated from it, parent: nb}
    - {id: svg, label: diagram.svg, parent: gen}
    - {id: ipplan, label: ip-plan.md, parent: gen}
    - {id: devs, label: devices.md, parent: gen}
    - {id: svc, label: services/shop-web1.md, parent: gen}
    - {id: hand, label: written by people, parent: nb}
    - {id: rbk, label: runbooks/, parent: hand}
    - {id: notes, label: design-notes/, parent: hand}
simulate:
  - caption: "NetBox holds devices, cables, addresses, services, contacts and dependencies, once."
    mark: {nb: {text: "one copy", tone: ok}}
  - caption: "A program reads the cables and writes the diagram. Nobody draws it, so it can't fall behind NetBox."
    mark: {svg: {text: "from cables", tone: info}}
  - caption: "The IP plan and the device list are tables written from prefixes, addresses and devices."
    mark: {ipplan: {text: "from prefixes", tone: info}, devs: {text: "from devices", tone: info}}
  - caption: "Each service gets a page with its owner and what it depends on."
    mark: {svc: {text: "owner, depends_on", tone: info}}
  - caption: "Runbooks and design notes are written by people, and link to the generated pages instead of copying their facts."
    mark: {rbk: {text: "links, not copies", tone: warn}, notes: {text: "links, not copies", tone: warn}}
```

```quiz
question: "sam renames core1's link to core2 from eth3 to eth5 and updates NetBox. Which documents must someone edit by hand?"
choices:
  - text: "None of the generated ones: the next build redraws the diagram and rewrites the tables from NetBox"
    correct: true
    why: "That is the point of generating them. A runbook that linked to the generated page, rather than copying the interface name, needs no edit either."
  - text: "The diagram, the IP plan and the device list, one by one"
    why: "That is the hand-kept world this module replaces; each copy is one more place to forget."
  - text: "NetBox's change log, to say what changed"
    why: "NetBox writes the change log itself on every change; sam adds a changelog_message to say why."
```

## Docs as code

Generated documents still need a home, a history and a check. The approach this module uses is called
**docs as code**: Write the Docs describes it as writing documentation "with the same tools as code":
issue trackers, version control (Git), plain-text markup such as Markdown, code reviews and automated
tests. You already know these from `gitops-primer` and `cicd-primer`; here they carry documents.

The reasons Write the Docs gives are about people as much as tools. Docs as code means "following the
same workflows as development teams", which "enables a culture where writers and developers both feel
ownership of documentation", and it lets a team "block merging of new features if they don't include
documentation" ([Write the Docs, Docs as Code](https://www.writethedocs.org/guide/docs-as-code/)). For a
network team the last benefit matters most: a change to the network's tools can be held back until the
documents it affects are right too.

For Copperleaf that means: the generated Markdown and SVG files live in the `netops/docs` repository in
the lab's Gitea, which shows both as pages. Hand-written runbooks and design notes live there too and are
changed by pull request, reviewed like any diff. A pipeline job runs discovery, compares it with NetBox,
regenerates the documents and publishes them. When the running network and NetBox disagree, the job
**fails**. A red run is the documentation telling you it is no longer true, before an on-call engineer
finds out the hard way.

```show
title: "One documentation run, two endings"
text: "The pipeline that rebuilds Copperleaf's docs, once with NetBox and the network in step, once after an unrecorded change."
simplifies: "Four of the five steps of the job docs-asbuilt-pipeline builds; its first, the checkout, is left out. The run's real output is in that lab."
scene:
  type: lanes
  lanes: [{ok: run 1}, {bad: run 2}]
  slots: [{disc: discover}, {cmp: compare to NetBox}, {gen: generate}, {pub: publish}]
simulate:
  - caption: "Run 1: discovery reads the network, and every link it finds is a cable in NetBox."
    pins: {now: cmp}
    mark: {ok.disc: {text: "links found", tone: ok}, ok.cmp: {text: "no differences", tone: ok}}
  - caption: "So the job regenerates the diagram and the tables, and pushes them to netops/docs."
    pins: {now: pub}
    mark: {ok.gen: {text: "diagram, tables", tone: ok}, ok.pub: {text: "pushed", tone: ok}}
  - caption: "Run 2: someone moved a cable and didn't record it. The compare step finds a link NetBox doesn't have."
    pins: {now: cmp}
    mark: {bad.disc: {text: "links found", tone: ok}, bad.cmp: {text: "1 difference", tone: bad}}
  - caption: "The job stops red and publishes nothing, so the published docs never show a network that isn't there. A person decides which side to fix."
    pins: {now: pub}
    mark: {bad.gen: {text: "skipped", tone: muted}, bad.pub: {text: "not published", tone: muted}}
```

```quiz
question: "The docs pipeline turns red after a change. What does that tell you?"
choices:
  - text: "The running network and NetBox disagree somewhere, so the documents can't be trusted until someone decides which side is wrong"
    correct: true
    why: "The compare step fails on any difference. The red run is the earliest warning that the reference no longer describes the network."
  - text: "The Markdown has a typo"
    why: "Generated Markdown is written by the program; a red run in this design comes from the comparison, not from spelling."
  - text: "Nothing: red runs are normal and can be retried"
    why: "Retrying doesn't change either side. The difference stays until NetBox or the network is fixed."
```

## Testing the documents

If documentation is kept like code, it can be tested like code. Write the Docs, whose guide described docs as
code above, opens its guide on testing with the reason: "Testing your documentation allows you to
make sure it is in a consistent state." The guide names the tests most teams start with, and says that
"The most useful tests are run on each commit of your project":

- **Does it build?** "The easiest automated check to do is to make sure your documentation builds
  properly." Documentation tools have stricter modes that also flag possible problems, such as Sphinx's
  nitpicky mode.
- **Do the links work?** "Making sure all the hyperlinks in your docs are working is a really great place
  to start." Tools such as Sphinx's `linkcheck` and HTMLProofer follow every link and report the broken
  ones.
- **Does the prose follow the rules?** "Linters are tools that automatically verify specific rules against
  your code or documentation." Vale, "a syntax-aware linter for prose", checks text against a style guide,
  such as Google's or Microsoft's.

Copperleaf's docs pipeline has one more test, and for a network it is the important one: **are the facts
true?** The step "NetBox against the network" compares the reference with what the routers report, and
the run stops if they disagree. A build check proves the pages can be made; the reconcile proves they
describe the network that is actually running. A spelling linter could pass a diagram with a cable that
was moved last month.

The tests also differ in what they can reach. The generated pages are tested by the pipeline every run,
because the program that writes them runs there. Hand-written pages are harder. A runbook can build,
have working links and pass a linter, and still tell you to drain edge1 with a command that changed two
releases ago. The only full test of a runbook is to run it, which is what `ops-runbooks` does: runbooks
are tried on the lab network, step by step, and a step that no longer works is a failed test.

A broken link is a small thing to a reader with time, and a large one at 2 a.m. The runbook for draining
edge1 links to the shop's service page, `services/shop-web1.md`, for the owner's name. If a change to the
generator renames that page, the runbook's link quietly leads nowhere, and the reader who needed the owner's name
now has to search for it. A link check on every commit finds it the day the page is renamed, not the
night it is needed.

```show
title: "Four tests, and which ones Copperleaf's pipeline runs"
text: "The tests Write the Docs names, plus the facts test this module adds."
simplifies: "The pipeline steps are docs-asbuilt-pipeline's; the link and prose checks are not part of the lab's workflow."
scene:
  type: lanes
  from: "docs-asbuilt-pipeline solution/task1: the steps of .gitea/workflows/docs.yaml"
  lanes: [{asks: the test asks}, {cl: in the pipeline}]
  slots: [{build: build}, {facts: facts}, {links: links}, {prose: prose}]
simulate:
  - caption: "Does it build? The Generate step writes every page from NetBox; if the program fails, the run fails and nothing is published."
    pins: {now: build}
    mark: {asks.build: {text: "do the pages build?", tone: info}, cl.build: {text: "Generate step", tone: ok}}
  - caption: "Are the facts true? The reconcile compares NetBox with the network before anything is generated. This is the test only a network team can write."
    pins: {now: facts}
    mark: {asks.facts: {text: "NetBox = network?", tone: info}, cl.facts: {text: "reconcile step", tone: ok}}
  - caption: "Do the links work? A link checker would catch a runbook pointing at a renamed page. The lab's workflow doesn't run one."
    pins: {now: links}
    mark: {asks.links: {text: "does every link resolve?", tone: info}, cl.links: {text: "not in the lab", tone: muted}}
  - caption: "Does the prose follow the style guide? A linter such as Vale checks it. Also not in the lab's workflow: a step a team adds next."
    pins: {now: prose}
    mark: {asks.prose: {text: "does it follow style?", tone: info}, cl.prose: {text: "not in the lab", tone: muted}}
```

```quiz
question: "A change to the generator renames services/shop-web1.md to services/web1-shop.md. The runbook for draining edge1 links to the old name. Which test would catch it on the day of the change?"
choices:
  - text: "A link check run on every commit to netops/docs"
    correct: true
    why: "A link checker follows every link in the pages and reports the ones that lead nowhere. Run on each commit, it fails the day the page is renamed."
  - text: "The reconcile, because it compares NetBox with the network"
    why: "The reconcile checks facts about cables and interfaces. Both NetBox and the network are unchanged here; only a file name moved."
  - text: "A prose linter, because the runbook's text is now wrong"
    why: "The runbook's words are still fine; it's the link target that is gone. A prose linter checks style, not where links lead."
```

## Who owns a page, and when it was last checked

A document without an owner decays, because nobody's job is to notice that it is wrong. ITIL 4 has a
practice for this too, **knowledge management**, whose purpose is "to maintain and improve the effective,
efficient, and convenient use of" information and knowledge across the organization (ITIL 4 practice
purposes, on the itsm.tools site). *Maintain* is the word that matters here: knowledge that nobody maintains is
knowledge that has started to go wrong.

At Copperleaf, ownership comes in two layers.

- **The facts have owners in NetBox.** Each device and service has contacts with roles. The shop's
  services start with sam as Operator; `docs-asbuilt-tour` adds priya as Owner. NetBox's own service is
  sam's, Gitea's is lee's with sam operating it. When a fact on a generated page is wrong, its owner is the
  person who decides what is right, and the fix goes into NetBox.
- **The pages have owners in the repository.** A hand-written runbook or design note has an author and a
  reviewer, both visible in Git. The generated pages are owned by whoever owns the generator and the
  pipeline: in this area, sam.

The second half of the heading is the one teams forget. A page needs a date that says when someone last
checked it was still right. `ops-runbooks` gives every runbook an **Owner** and a **Last tested** line for
exactly this reason. Git already records when a file last changed (`git log -1 -- FILE` prints the newest
commit that touched it), but a change date is not a check date.

A typo fixed last week
moves the date without anyone reading the steps; a runbook untouched for a year may be exactly right. An
old date doesn't prove a page is wrong. It tells the owner it is time to look.

NetBox has no review-date field, but its custom fields can hold one: the type **Date** holds "A date in ISO
8601 format", year, month and day, so a team can add `last_reviewed` to devices or services, the same way this
module adds `depends_on`. For files in Git, the date can live in the file itself, and a pipeline can read
it, as the next fold shows. Copperleaf's labs don't add either; they are a step you would take when the
hand-written pages grow past a handful.

```show
title: "Who owns what at Copperleaf"
text: "The owners and operators NetBox records for each service, and what that leaves open."
simplifies: "Services only; devices have contacts too (sam, Operator, on the routers). No review dates are recorded in the lab."
scene:
  type: table
  from: "configs/copperleaf-netbox.yml (services, contacts); docs-asbuilt-tour solution/task1"
tables:
  ipam.services:
    columns: [device, service, owner, operator, last reviewed]
    rows:
      - [web1, shop, "(none yet)", sam, "(no field)"]
      - [web2, shop, "(none yet)", sam, "(no field)"]
      - [netbox, netbox, sam, "", "(no field)"]
      - [git, gitea, lee, sam, "(no field)"]
simulate:
  - caption: "As NetBox is first loaded, the shop has an operator but no owner: nobody to ask before it is touched."
    mark: {ipam.services: {web1: {owner: bad}, web2: {owner: bad}}}
  - caption: "docs-asbuilt-tour's first task adds priya as Owner of both shop services, with a changelog_message naming the ticket."
    tables: {ipam.services: {set: [[web1, shop, priya, sam, "(no field)"], [web2, shop, priya, sam, "(no field)"], [netbox, netbox, sam, "", "(no field)"], [git, gitea, lee, sam, "(no field)"]]}}
    mark: {ipam.services: {web1: {owner: ok}, web2: {owner: ok}}}
  - caption: "NetBox's own service is sam's; Gitea is lee's, with sam operating it. Every service now has someone whose job is to notice when it is described wrongly."
    mark: {ipam.services: {netbox: {owner: info}, git: {owner: info}}}
  - caption: "What's still missing is a date: nothing records when anyone last checked these entries. A Date custom field, last_reviewed, would."
    mark: {ipam.services: {web1: {last reviewed: warn}, web2: {last reviewed: warn}, netbox: {last reviewed: warn}, git: {last reviewed: warn}}}
```

<details class="deeper"><summary>Going deeper: a review date a pipeline can check</summary>

One open-source project at Microsoft, `physical-ai-toolchain`, shows how far this can be automated. Every Markdown file
of its project carries a field, `ms.date`, in its front matter: "`ms.date` reflects the edit date in ISO
8601 format", such as 2026-12-25. Two workflows read it:

- a weekly one, which runs every Monday morning, "checking all markdown files", and flags those past
  the "90-day freshness threshold";
- one on pull requests, which "checks only modified files during PR review and blocks merges when stale
  documentation is detected".

On review, the author checks the content, fixes what is out of date and sets `ms.date` to the day's date.
Reviewers ask, among other things, whether "commands run successfully", which is the runbook test from the
previous section, made a review question (Microsoft physical-ai-toolchain, Documentation Maintenance).

The same pattern fits `netops/docs`. Each runbook already has its Last tested date; a pipeline step
could list the ones older than the team's window and open an issue for each owner.

Two cautions come with it. First, the date must be set by a person who read the page, not by a script that bumps it: a date
nobody earned is worse than none, because it looks like a check. Second, pick the window by how fast the
page goes wrong, not by one number for everything. A runbook for a router that changes weekly needs a
shorter window than the design note on why Copperleaf has two sites.

</details>

```quiz
question: "The runbook for restoring web1 was last changed 14 months ago. What does that tell you?"
choices:
  - text: "Only that its owner should check it: an old date is a prompt to review, not proof the steps are wrong"
    correct: true
    why: "A change date says when the file was edited, not whether it is still right. The owner reads it, tries the steps if needed, and records the review."
  - text: "That it is wrong and should be deleted"
    why: "A runbook can stay right for years if the system it describes doesn't change. Deleting it leaves the next person with nothing."
  - text: "That it is right, since nobody has needed to change it"
    why: "Nobody changing a page can also mean nobody looked. Only a review says whether the steps still match web1."
```

## The operations loop

The six modules of this area follow one loop, and documentation is where it starts and where it comes
back to. Each step reads what the one before it left, and gives something back:

1. **Docs** (this module): what exists, who owns it, what depends on what.
2. **Runbooks** (`ops-runbooks`): the steps for routine tasks, written against the docs.
3. **Change** (`ops-change`): a change request reads the dependencies to find who is affected, and uses a
   runbook to do the work.
4. **On-call** (`ops-oncall`): a page goes to a person, who reads the contacts and the runbook.
5. **Incident** (`ops-incident`): a commander runs the response and keeps the incident record.
6. **Postmortem** (`ops-postmortem`): the written record of what happened and the follow-up actions.

The arrow back is what makes it a loop. A postmortem's actions are often "the diagram was wrong", "the
runbook missed a step" or "nobody knew who owned this": fixes to the documents, which the next change and
the next page then read.

```show
title: "The loop, step by step"
text: "What each step of the area reads, and what it gives back."
simplifies: "One line per step; each module's primer draws its own step in detail."
scene:
  type: lanes
  lanes: [{reads: reads}, {gives: gives back}]
  slots: [{docs: docs}, {rb: runbooks}, {chg: change}, {oc: on-call}, {inc: incident}, {pm: postmortem}]
simulate:
  - caption: "Docs read the running network and NetBox, and give everyone the same picture."
    pins: {now: docs}
    mark: {reads.docs: {text: "network, NetBox", tone: info}, gives.docs: {text: "diagram, owners", tone: ok}}
  - caption: "Runbooks are written against that picture and give the steps for routine tasks."
    pins: {now: rb}
    mark: {reads.rb: {text: "diagram, services", tone: info}, gives.rb: {text: "tested steps", tone: ok}}
  - caption: "A change reads the dependencies to see who is affected, and follows a runbook."
    pins: {now: chg}
    mark: {reads.chg: {text: "depends_on, runbook", tone: info}, gives.chg: {text: "a recorded change", tone: ok}}
  - caption: "On call, the page and the contacts say who acts; the runbook says how."
    pins: {now: oc}
    mark: {reads.oc: {text: "contacts, runbook", tone: info}, gives.oc: {text: "a response", tone: ok}}
  - caption: "An incident reads the service pages to scope the impact, and keeps a living record."
    pins: {now: inc}
    mark: {reads.inc: {text: "service pages", tone: info}, gives.inc: {text: "incident record", tone: ok}}
  - caption: "The postmortem reads that record, and its actions go back to the docs and runbooks. The loop starts again."
    pins: {now: pm}
    mark: {reads.pm: {text: "incident record", tone: info}, gives.pm: {text: "fixes to the docs", tone: warn}}
```

```quiz
question: "A postmortem finds that the on-call engineer called the wrong person because the shop's owner had changed. Where does the fix go?"
choices:
  - text: "Into NetBox: update the shop's owner contact, so every generated service page and the next page read the right name"
    correct: true
    why: "The contact lives once, in the reference. Fixing it there fixes every document generated from it, which is the loop closing."
  - text: "Into the postmortem only, so people remember next time"
    why: "A finding nobody acts on leaves the document wrong; the next engineer reads the same stale contact."
  - text: "Into the runbook, by typing the new owner's name in each one"
    why: "That makes several copies of a fact NetBox already holds; the next change of owner breaks them all again."
```

## What goes wrong and how you'd see it

Documentation rarely fails all at once. It goes wrong one fact at a time, quietly, and the question for
each failure is how early you find out. Six failures come up again and again; each has a signal you can
look for.

- **The network changed and NetBox didn't.** A cable was moved during approved work and nobody updated
  the record, as with Copperleaf's core1-core2 link after CHG-0931. *How you'd see it:* the reconcile
  lists the link twice, once as NetBox only and once as discovered only, and the docs run turns red.
- **NetBox changed and the network didn't.** Someone edits a record, in the browser or by script, and
  the routers carry on as before. *How you'd see it:* the same red run, from the other side. Gitea never
  sees a NetBox edit, so nothing starts a run because of it: the one that finds it is the next run,
  whatever starts it.
- **A fact was copied instead of linked.** A runbook typed out an interface name or an owner's phone
  number. NetBox and the generated pages were fixed; the copy wasn't. *How you'd see it:* nothing
  automatic. The runbook's expected output stops matching the first time someone follows it, which is
  why `ops-runbooks` tests runbooks by running them.
- **A generated page was edited by hand.** Someone fixed a typo in `site/` directly. *How you'd see it:*
  the next run overwrites the edit. `git log --author=ci -- site` lists every publish; a commit to `site/`
  by anyone else is a hand edit (`docs-asbuilt-pipeline`).
- **The owner moved on.** priya changes teams, and the shop's Owner contact still names her. *How you'd
  see it:* a page or a change request goes to the wrong person, and a postmortem finds it. Only a review,
  by the owner of the record, catches it earlier.
- **The history ran out.** A difference is found, and the change log that would say why is older than the
  retention window. *How you'd see it:* the cable's Changelog tab in NetBox is empty for the date you need,
  and only a journal entry, a ticket or Git history can answer.

Two of the six are found by a machine and four by a person. That split is the reason for the module's
design. The facts that discovery can check are checked on every run; the rest need an owner who reads
them and a date that says when.

The second failure looks like this in `docs-asbuilt-pipeline`'s second Part. Someone marked the
edge1-edge2 cable as planned in NetBox; the routers still run the link. The next run failed, and the
reconcile said why.

```show
title: "A NetBox-only change, as the next run reports it"
text: "The captured run from docs-asbuilt-pipeline after the edge1-edge2 cable was marked planned in NetBox."
simplifies: "Two captured outputs, trimmed (… marks what was cut): the run's result, then the reconcile run by hand."
scene: {type: terminal, host: "root@ctl", prompt: "#", from: "docs-asbuilt-pipeline, a captured run after Task 2"}
simulate:
  - caption: "The cable is marked planned in NetBox, and the run started afterward fails. Nothing changed on edge1 or edge2."
    run:
      cmd: docs-wait-run "$before"
      out: "docs-wait-run: waiting (at most 600 s) for a run of netops/docs newer than 1\nrun 2: failure"
      hl: {"run 2: failure": bad}
  - caption: "The reconcile, run by hand with a fresh discovery, shows why: a link the network runs and NetBox no longer counts as documented."
    run:
      cmd: "docs-collect -o /tmp/discovery.json >/dev/null; docs-reconcile /tmp/discovery.json"
      out: "docs-reconcile: NetBox http://netbox against discovery of 2026-12-25T00:09:10Z\n\nlinks in both: 11\n\nNetBox only (documented, not seen): 0\n\ndiscovered only (seen, not documented): 1\n  edge1 eth4 -- edge2 eth4   [lldp]\n…"
      hl: {"edge1 eth4 -- edge2 eth4": warn}
  - caption: "The record changed, not the network. A person now decides which side is right, with the ticket in hand. The published docs still show the last green run."
    run:
      hl: {"discovered only (seen, not documented): 1": info}
```

```quiz
question: "priya moved to another team three months ago. The shop's service page still names her as Owner, and the docs pipeline has been green every day since. Why didn't the pipeline catch it?"
choices:
  - text: "The pipeline checks NetBox against the network, and the network can't say who owns the shop; only a review by a person can"
    correct: true
    why: "Discovery sees cables, addresses and neighbors. Ownership is a fact about people, so it is checked by an owner's review, not by a run."
  - text: "The pipeline is broken: a green run should have failed"
    why: "Nothing it checks changed. A green run means NetBox and the network agree, and they do."
  - text: "Contacts are not stored in NetBox"
    why: "They are: priya is a contact assigned to the shop with the role Owner. That's why every generated page shows her name, the wrong one now."
```

## Summary

- Every operations task starts with a question that a document answers, so written answers let the next person on call act without waking the one who knows.
- Diátaxis sorts documentation into four kinds: a tutorial teaches, a how-to guide gets a job done, reference describes what is, and explanation says why. Each gets worse when it tries to be another.
- Every network's documents must hold five things: a diagram, an IP plan, a device list, the services with their dependencies, and the contacts.
- A dependency you don't run, such as a provider's circuit, is recorded with what it is, the name its owner knows it by, and who to call.
- NetBox is the one reference. The diagram, the tables and the service pages are generated from it, and people write only runbooks and design notes by hand.
- The docs pipeline compares NetBox with the running network and stops red when they differ, so it never publishes a network that isn't there.
- No pipeline can check a fact about people, such as who owns the shop. That takes an owner's review and a date that says when it was done.
- Documentation is where the operations loop starts and ends: a postmortem's actions often go back into the documents.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Runbook | written steps for one operational task; in Diátaxis's terms a how-to guide | Four kinds of documentation |
| Reference documentation | a description of what exists, to look things up in: a diagram, an IP plan, a device list | Four kinds of documentation |
| Design note | a document that explains a decision and the alternatives it turned down | Four kinds of documentation |
| Service | in NetBox, an application that runs on a device and listens on a protocol and port | What every network's documents must hold |
| Dependency | something a service needs in order to work | What every network's documents must hold |
| Contact | in NetBox, a person or team assigned to an object with a role, such as owner | What every network's documents must hold |
| Circuit ID | the provider's own name for a line, and the first thing its operations center asks for | Dependencies outside your own network |
| Generated document | a document that a program writes from data, so it follows its source | NetBox as the reference, everything else generated |
| Change log | NetBox's automatic record of each change, with copies from before and after, kept for 90 days by default | NetBox as the reference, everything else generated |
| Journal entry | a note a person writes about an object, kept as long as the object | NetBox as the reference, everything else generated |
| Docs as code | keeping documentation with the tools of code: plain text, Git, review and automated checks | Docs as code |
| Reconcile | comparing NetBox with what the network reports, and listing each difference | Testing the documents |

## Check your understanding

1. Sort these into Diátaxis's four kinds: "how to restore web1 from backup", "the Copperleaf IP plan",
   "why the shop runs at two sites", "your first NetBox change, step by step".

   <details class="deeper"><summary>Answer</summary>

   How-to guide, reference, explanation, tutorial. The first serves someone doing a job, the second is
   consulted, the third explains a decision, the fourth teaches by guided doing.

   </details>

2. Name the five things every network's documents must hold, and the NetBox object for each.

   <details class="deeper"><summary>Answer</summary>

   Diagram (cables), IP plan (prefixes and IP addresses), device list (devices), services with their
   dependencies (services with a custom field) and contacts (contacts assigned with a role).

   </details>

3. Why is the diagram generated from NetBox instead of drawn by hand?

   <details class="deeper"><summary>Answer</summary>

   A hand-drawn diagram is a second copy of the cabling, and copies fall behind. Generated from NetBox's
   cables, it is right whenever NetBox is, and the pipeline checks NetBox against the network.

   </details>

4. What is the difference between a change-log record with a `changelog_message` and a journal entry?

   <details class="deeper"><summary>Answer</summary>

   NetBox writes a change record itself, with before and after copies; the message adds why (the ticket).
   A journal entry is a note a person writes about an object, kept for the object's life, with no data
   change attached.

   </details>

5. How does a postmortem feed back into this module?

   <details class="deeper"><summary>Answer</summary>

   Its follow-up actions often fix documentation: a wrong cable, a missing dependency, an old owner. Those
   fixes go into NetBox or the runbooks, and the next change and the next page read them.

   </details>

6. What three things must the documents hold about a dependency you don't run, such as isp1's circuit?

   <details class="deeper"><summary>Answer</summary>

   What it is (the circuit, its cable and addresses), the name its owner knows it by (the circuit ID,
   CL-ISP1-0042) and who to call (the contact with the role Provider NOC).

   </details>

7. Name two tests a docs pipeline can run besides the reconcile, and one thing no pipeline can check.

   <details class="deeper"><summary>Answer</summary>

   Any two of: the build (do the pages generate?), a link check, a prose linter. No pipeline can check a
   fact about people, such as whether the shop's owner is still priya; that takes an owner's review, with
   a date that says when it was done.

   </details>

## Where you'll see this

- `docs-reading-discovery`: what the running network says about itself, and how it is compared with
  NetBox.
- `docs-asbuilt-tour`: Copperleaf's NetBox read as a newcomer would, then contacts, services, the
  `depends_on` field and journal entries added.
- `docs-asbuilt-discover` and `docs-asbuilt-reconcile`: discovery collected from every node, and the
  differences fixed on the right side.
- `docs-asbuilt-generate`: the diagram, IP plan, device list and service pages generated from NetBox.
- `docs-asbuilt-pipeline`: the documents rebuilt by a pipeline that fails on drift.
- `ops-runbooks`, `ops-change`, `ops-oncall`, `ops-incident`, `ops-postmortem`: the rest of the loop,
  each reading the documents this module publishes.

## Reference

- [Google SRE book, Introduction](https://sre.google/sre-book/introduction/): a playbook "produces roughly a 3x improvement in MTTR"; "roughly 70% of outages are due to changes in a live system"; Benjamin Treynor Sloss joining Google in 2003 to run a seven-engineer "Production Team" that became Google's SRE team; no playbook "is a substitute for smart engineers"; the sysadmin approach, its cost of manual intervention for change management and event handling, and SRE as "what happens when you ask a software engineer to design an operations team" (Introduction; why operations runs on documents).
- [Google SRE book, ch. 14 Managing Incidents](https://sre.google/sre-book/managing-incidents/): the incident commander keeps "a living incident document" (why operations runs on documents; the loop).
- [Google SRE book, ch. 15 Postmortem Culture](https://sre.google/sre-book/postmortem-culture/): the definition of a postmortem as a written record with follow-up actions (why operations runs on documents; the loop).
- [Diátaxis](https://diataxis.fr/): four needs and four forms; the two axes, action and knowledge, acquiring and applying skill (four kinds of documentation); adopted "in hundreds of documentation projects", the Gatsby and Cloudflare quotes (Introduction).
- [NetBox README](https://github.com/netbox-community/netbox/blob/main/README.md): "the go-to solution for modeling and documenting network infrastructure for thousands of organizations worldwide" (Introduction).
- [Diátaxis: Tutorials](https://diataxis.fr/tutorials/), [How-to guides](https://diataxis.fr/how-to-guides/), [Reference](https://diataxis.fr/reference/), [Explanation](https://diataxis.fr/explanation/): the definitions quoted, the recipe and map comparisons (four kinds of documentation).
- [NIST CSWP 29, The NIST Cybersecurity Framework (CSF) 2.0 (February 2024)](https://nvlpubs.nist.gov/nistpubs/CSWP/NIST.CSWP.29.pdf): ID.AM-01, ID.AM-02 and ID.AM-03 in Appendix A (what every network's documents must hold).
- [NetBox documentation: Services](https://netboxlabs.com/docs/netbox/models/ipam/service/): a service "represents a layer seven application available on a device or virtual machine" (what the documents must hold).
- [NetBox documentation: Custom fields](https://netboxlabs.com/docs/netbox/customization/custom-fields/): why custom fields exist; the object and multiple-object types (what the documents must hold).
- [NetBox documentation: Contacts](https://netboxlabs.com/docs/netbox/features/contacts/) and [Contact model](https://netboxlabs.com/docs/netbox/models/tenancy/contact/): contacts, contact roles and groups; no limit on assigned contacts (what the documents must hold).
- [NetBox documentation: Cables](https://netboxlabs.com/docs/netbox/models/dcim/cable/): a cable joins A and B endpoints; statuses active, planned, decommissioning (NetBox as the reference).
- [NetBox documentation: Change logging](https://netboxlabs.com/docs/netbox/features/change-logging/): before and after copies, time and user, one request ID per request (NetBox as the reference).
- [NetBox v4.4 release notes](https://netboxlabs.com/docs/netbox/v4.4/release-notes/version-4.4): changelog messages (#19713) in v4.4.0 (NetBox as the reference).
- [NetBox documentation: REST API, changelog messages](https://netboxlabs.com/docs/netbox/integrations/rest-api/): the `changelog_message` field on create, update and delete (NetBox as the reference).
- [NetBox documentation: Journaling](https://netboxlabs.com/docs/netbox/features/journaling/): journal entries, their kinds, and that they persist for the object's life (NetBox as the reference).
- [Write the Docs: Docs as Code](https://www.writethedocs.org/guide/docs-as-code/): documentation written "with the same tools as code" and the tools listed; the benefits listed (same workflows, shared ownership, blocking merges without documentation); Riona MacNamara on Google (Introduction; docs as code).
- [Diátaxis: The map, "Blur and collapse" and "Expectations and guidance"](https://diataxis.fr/map/): the natural affinity between neighboring kinds, blurring and collapse; clear expectations and guidance (four kinds of documentation).
- [Diátaxis: Colophon](https://diataxis.fr/colophon/): the work of Daniele Procida; the earlier presentation at Divio, 2014-2021; software product documentation; the 2021 Software Sustainability Institute Fellowship; internal corporate documentation (Introduction).
- [NetBox documentation: Introduction](https://netboxlabs.com/docs/netbox/introduction/): Origin Story (Jeremy Stretch, DigitalOcean, 2015, network provisioning; open source in June 2016); Design Philosophy, "Serve as a 'Source of Truth'" (desired state versus operational state, vetted by a human) (Introduction; NetBox as the reference).
- [Diátaxis: The compass](https://diataxis.fr/compass/): the two questions and the four-way table; "troubled by a sense of doubt" (Going deeper: the Diátaxis compass).
- [itsm.tools, ITIL 4 management practices](https://itsm.tools/34-itil-4-management-practices/): the purposes of the service configuration management and knowledge management practices (Going deeper: ITIL 4's words; who owns a page).
- [PeopleCert, ITIL 4 Practitioner: Service Configuration Management](https://www.peoplecert.org/browse-certifications/it-governance-and-service-management/ITIL-1/itil-4-practitioner-service-configuration-management-3800): "accurate and reliable information about the configuration of services", "when and where it is needed" (Going deeper: ITIL 4's words).
- [NetBox documentation: Circuits](https://netboxlabs.com/docs/netbox/models/circuits/circuit/) and [Providers](https://netboxlabs.com/docs/netbox/models/circuits/provider/): a circuit's ID, type, status choices and commit rate in kilobits per second; a provider's definition (Going deeper: NetBox's circuit and provider objects).
- `labs/ops-docs/asbuilt/configs/copperleaf-netbox.yml` (this repository): Copperleaf's sites, devices, cables, prefixes, services, contacts and journal, the source of the cards in this lesson (dependencies outside your own network; who owns a page).
- [NetBox documentation: Miscellaneous parameters, `CHANGELOG_RETENTION`](https://netboxlabs.com/docs/netbox/configuration/miscellaneous/): default 90 days, 0 to retain indefinitely, and the advice to delete old entries periodically if you do (NetBox as the reference; Going deeper: 90 days of change log).
- [Write the Docs: Testing your documentation](https://www.writethedocs.org/guide/tools/testing/): build checks, link checks (Sphinx `linkcheck`, HTMLProofer), prose linters (Vale), tests on each commit (testing the documents).
- [NetBox documentation: Custom fields](https://netboxlabs.com/docs/netbox/customization/custom-fields/): the Date type, a date in ISO 8601 format (who owns a page).
- [Microsoft physical-ai-toolchain: Documentation Maintenance](https://microsoft.github.io/physical-ai-toolchain/contributing/documentation-maintenance): `ms.date`, the 90-day freshness threshold, the weekly and pull-request workflows, the review criteria (Going deeper: a review date a pipeline can check).
- `docs-asbuilt-pipeline` (this repository): the captured run after Task 2 and `git log --author=ci -- site` (what goes wrong and how you'd see it).
