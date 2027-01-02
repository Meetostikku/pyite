# Buying SD-WAN and SASE: questions before you sign

## Introduction

**The problem.** Every Software-Defined Wide Area Network (SD-WAN) offer promises the same things: better paths, fewer
outages, simpler operation. Secure Access Service Edge (SASE) offers add security for every user, wherever
they are. The promises are hard to compare and easy to sign. This lesson doesn't rank products, and names
none. It gives you a way to read any offer: what it has to state in writing, who will do which part of the
work, what changes when one provider sells both halves or several providers sell one each, what happens on
the days after you sign (upgrades, backups, changes), and the questions that separate an offer you
understand from one you hope works.

**Where it came from.** The reading `sdwan-reading-mef` tells where MEF 70.2, the standard this lesson
reads offers against, came from. The word SASE is as old as MEF 70's first version: the National
Institute of Standards and Technology (NIST) recounts in NIST SP 800-215 that the analyst firm Gartner
coined it in 2019, for an architecture that converges networking and security and delivers
them as a cloud service, and `sse-primer` tells that story in full.

**Where this lesson fits.** This is the third lesson of Designing and running an SD-WAN, the SD-WAN area's
last module, after `sdwan-reading-mef` and `sdwan-reading-design`. It closes the readings; the labs
`sdwan-network`, `sdwan-dual-edge` and `sdwan-troubleshooting` follow, and `sdwan-network` is the network
whose controller, upgrades and rollouts the later sections use as examples.

## Before you start

This lesson applies three earlier ones:

- `sdwan-reading-mef`: the vocabulary of MEF 70.2, the MEF Forum's (now the Mplify Alliance's) standard for
  what an SD-WAN service agreement contains.
- `wan-reading-overlay-control`: what edges do when the controller is gone, and how a new edge proves it
  belongs to the network.
- `security-reading-zero-trust`: the candid costs of sending traffic through someone else's network, and six
  questions to ask.

## What you are actually buying

MEF 70.2 defines an SD-WAN service as an agreement on the values of a list of **service attributes**: the
user network interfaces (UNIs, the points where your network hands traffic to the service), the zones, the
application flow specifications, the policies, the underlay services (the lines and Internet accesses the
service runs over), the availability and repair objectives (`sdwan-reading-mef`). That list is the most useful thing you can bring to a purchase. An offer
that can't say what value it puts in each line hasn't told you what you get.

Three facts from the standard frame the rest:

- **The values can be reached in several ways**: the provider imposes one, you pick from its options, you
  ask and it accepts, or you negotiate (§7.1). Know which applies to each line. A provider whose policy
  criteria are fixed sells a product; one that accepts your values sells a service built for you.
- **The provider's network may be a black box** (§7.3), and it may own none, some or all of the underlay
  lines (§6). Some lines may stay your own contracts.
- **Measurement and repair are written in your terms.** Performance is defined from UNI to UNI (§13), and
  availability and mean time to repair (MTTR) are counted per agreed reporting period, from outages whose
  start and end both sides agreed how to recognize (§11.7, §11.8).

```show
title: The lab company's intent, read as an offer
text: The intent file of sdwan-network, line by line, next to the MEF 70.2 attribute it fills and what a provider's offer would have to state for the same line.
simplifies: Six of the intent's lines; site addresses, AS numbers and the guest segment's interfaces left out. The middle column is the lab's own file; the right column is this lesson's reading of MEF 70.2.
scene:
  type: table
  from: "sdwan-network configs/ctl.sh (/etc/sdwan/intent.yaml); MEF 70.2 §6, §7.1, §11.7"
tables:
  attributes:
    columns: [MEF 70.2 line, in the lab's intent, an offer must say]
    rows:
      - [underlay services, "mpls, inet, lte (backup)", "which lines, whose contract"]
      - [flow specifications, "voice: udp dport 4000-4999", which match criteria you get]
      - [policies, voice prefers mpls, which criteria you may set]
      - [Internet breakout, 198.51.100.12/30 at 4 sites, "which sites, which addresses"]
      - [zones, guest at hq br1 br2, how zones are kept apart]
      - [availability, (not in the file), "value, period, outage"]
simulate:
  - caption: "The underlay: three transports, LTE marked as a backup. In an offer, each line is either the provider's or yours to buy (MEF 70.2 §6)."
    mark: {attributes: {underlay services: info}}
  - caption: "Flow specifications and policies: in the lab you wrote both. An offer has to say which match criteria and which policy criteria you may set yourself, and which are fixed (§7.1)."
    mark: {attributes: {underlay services: null, flow specifications: info, policies: info}}
  - caption: "Breakout and zones: the lab names the SaaS addresses and the four sites that send them straight out, and the sites in the guest segment. An offer needs the same detail."
    mark: {attributes: {flow specifications: null, policies: null, Internet breakout: info, zones: info}}
  - caption: "The last line is empty in the lab, because nobody promised anything. In a purchase it is the line you pay for, and it needs a value, a period and an agreed outage definition (§11.7)."
    mark: {attributes: {Internet breakout: null, zones: null, availability: warn}}
  - caption: "In the end, every line of the lab's file has a line in an offer. An offer that leaves one empty hasn't said what you get there."
    mark: {attributes: {availability: bad}}
```

The Mplify Alliance's SASE standard, Mplify 117.1 (*SASE Service Attributes and Service Framework
Revision*, June 2025), does the same for the combined service: it defines the attributes a subscriber and a
provider agree on, describes behavior from the subscriber's side, and puts every requirement on the
provider (§6).

```quiz
question: "An offer's policy section reads 'Application policies: provider-defined templates, changes by request'. Which of MEF 70.2's ways of agreeing a value is that, and what does it tell you?"
choices:
  - text: "The provider imposes or offers a choice of values: you are buying a product, so check each template fits before you sign"
    correct: true
    why: "Fixed templates are values the provider sets (§7.1). Fine if they fit; a policy you need and no template has is a gap you find before the contract, not after."
  - text: "It is negotiated, so any policy you need can be added later"
    why: "Nothing in 'templates' says the provider accepts your values. Negotiation has to be written down to exist."
  - text: "Policies are outside MEF 70.2, so it doesn't matter"
    why: "Policies and their criteria are a core part of MEF 70.2's attribute list (Tables 5 and 6)."
```

## Who does the work: managed, co-managed, do-it-yourself

The same SD-WAN can be run three ways. The difference is who holds each job, not which technology is used.

| Job | Managed service | Co-managed | Do-it-yourself |
|---|---|---|---|
| Edges: install, patch, replace | provider | provider | you |
| Controller: run, back up, upgrade | provider | provider | you, or the vendor's cloud |
| Policies: write and change | provider, on request | you, through the provider's portal | you |
| Underlay lines | provider, or yours (§6) | either | you |
| Monitoring and first response | provider | shared | you |
| Who you call at 03:00 | the provider | depends on what broke | your own team |

```show
title: One network, three ways to run it
text: Step through the table one column at a time, to see which jobs move to you.
simplifies: The table above as a picture; real contracts split some jobs further (a provider may patch edges you own, for example).
scene:
  type: lanes
  from: "this lesson's table; MEF 70.2 §6 (underlays) and §6.2 (portal and API)"
  lanes: [{edges: edges}, {ctl: controller}, {pol: policies}, {ul: underlay}, {mon: monitoring}, {call: 03:00 call}]
  slots: [{man: managed}, {co: co-managed}, {diy: do-it-yourself}]
simulate:
  - caption: "Managed: the provider holds every job, and you change a policy by asking. You get staff and a contract; you give up speed of change and some visibility."
    pins: {now: man}
    mark: {edges.man: {text: provider, tone: info}, ctl.man: {text: provider, tone: info}, pol.man: {text: "provider, on request", tone: info}, ul.man: {text: provider or yours, tone: info}, mon.man: {text: provider, tone: info}, call.man: {text: the provider, tone: info}}
  - caption: "Co-managed: the policies move to you, through the provider's portal. Monitoring is shared, so who you call depends on what broke."
    pins: {now: co}
    mark: {edges.co: {text: provider, tone: info}, ctl.co: {text: provider, tone: info}, pol.co: {text: "you, via portal", tone: ok}, ul.co: {text: either, tone: muted}, mon.co: {text: shared, tone: warn}, call.co: {text: depends what broke, tone: warn}}
  - caption: "Do-it-yourself: every job is yours; the controller may still run in the vendor's cloud. You get control and visibility, and need a team that can run it at 03:00."
    pins: {now: diy}
    mark: {edges.diy: {text: you, tone: ok}, ctl.diy: {text: you or vendor cloud, tone: ok}, pol.diy: {text: you, tone: ok}, ul.diy: {text: you, tone: ok}, mon.diy: {text: you, tone: ok}, call.diy: {text: your own team, tone: warn}}
  - caption: "In the end the choice is a row-by-row one: keep the jobs your team does well, pay for the rest."
    pins: {now: null}
```

MEF 70.2 notes that a service typically comes with a portal or an Application Programming Interface (API)
that shows health and performance and may let the subscriber define flow specifications and policies
(§6.2). Whether you may change a policy yourself, and how fast a change requested from the provider is
made, is what separates managed from co-managed in practice.

The standard leaves room for both. It doesn't constrain how the two sides agree a value, and it gives an
example of the flexible end: a provider that lets the subscriber pick an initial value from a fixed set
might also let it change that choice at any time during the service ([MEF 70.2
§7.1](https://www.mplify.net/wp-content/uploads/MEF-70.2.pdf)).

So "can I change it later, and how?" is a question per attribute, not per contract. In principle a provider
could fix the underlays for the life of the service and still let you edit flow specifications every day;
the standard doesn't say which attributes any provider allows.

None of the three is better in general. A managed service buys staff and a contract; it costs flexibility
and visibility. Do-it-yourself buys control and visibility; it costs a team that knows the product well
enough to run it at 03:00. The useful question is which jobs your team can do well, and to pay someone for
the rest.

Even if you run it yourself, write the attribute list. It becomes your design record, and the first thing a
new engineer or a future provider reads.

```quiz
question: "A retailer's two network engineers change application policies every week for new store systems, but nobody is on call at night. Which model fits, and why?"
choices:
  - text: "Co-managed: the engineers keep the policies, which change often, and the provider holds the night shift and the edges"
    correct: true
    why: "Split by job: the weekly work stays with the people who know the systems; the 03:00 call goes to staff who are awake."
  - text: "Managed: it is always cheaper"
    why: "Price isn't the point here. A weekly policy change by request adds a ticket and a wait to every new system."
  - text: "Do-it-yourself: two engineers are enough to run anything"
    why: "They can write policies, but nobody answers a 03:00 outage. Do-it-yourself needs the night shift too."
```

## One provider or several

SASE joins two halves: the network (SD-WAN) and security functions such as a secure web gateway (SWG), a
cloud access security broker (CASB), zero trust network access (ZTNA) and a firewall in the provider's
points of presence (PoPs, the provider's sites where traffic is inspected). The services inside are not new,
only delivered together as a single package, as NIST notes in NIST SP 800-215.

You can buy the halves from one provider or from two (or more), joined by tunnels from your edges to the
security provider's PoPs.

```mermaid
flowchart LR
  subgraph one[One provider]
    b1[branch edge] -- tunnel --> p1[provider's PoP:<br/>SD-WAN hub + security]
    p1 --> i1[Internet]
    c1[one controller,<br/>one policy] -.-> b1
    c1 -.-> p1
  end
  subgraph two[A provider per half]
    b2[branch edge<br/>SD-WAN vendor] -- tunnel --> p2[security provider's PoP]
    p2 --> i2[Internet]
    c2[SD-WAN controller] -.-> b2
    c3[security console] -.-> p2
  end
```

Mplify 117.1 is useful here because it describes the service, not the seller. Four of its points matter
for this choice:

- **Security functions are building blocks.** It defines atomic functions (filtering by IP, port and
  protocol; Domain Name System (DNS) filtering; URL filtering; malware detection; data loss prevention
  (DLP); a proxy; and more) and says vendors combine them into packages such as an SWG or a firewall (§7.9,
  §9.6). Ask for an offer in those atoms, not in package names.
- **The functions can sit anywhere.** Its examples place them at the user's edge, at the target's edge,
  inside the service, in one box on the customer's premises, or only in the cloud (§7, Appendix A).
- **If both halves apply security, your policy still rules.** When security functions are implemented in
  both the SASE and the SD-WAN service, the SASE provider must apply them as the subscriber's SASE policy
  says (§11, requirement `R152`).
- **The SD-WAN half gets constrained.** When an SD-WAN carries a SASE service, Mplify 117.1 requires a full
  mesh between SASE edges (§11.5) and no Internet breakout (traffic leaving straight from the branch) in the
  SD-WAN's policies, since a session must
  leave through a SASE UNI (§11.6), and it requires the SASE's application flow specifications to be a
  subset of the SD-WAN's, so the two forward the same packets the same way (§11.9, `CR11`). Two providers
  have to keep those in step.

```show
title: A provider per half, on a bad day
text: Step through one web request from a branch, then the same request when the tunnel between the two halves fails.
simplifies: One branch, one security PoP, one Internet; the SD-WAN's own hubs and the second PoP left out. The two consoles stand for the two providers' views.
stage:
  nodes:
    br: {at: [120, 250], label: branch edge}
    pop: {at: [500, 250], label: security PoP}
    inet: {at: [880, 250], label: Internet}
    sdc: {at: [120, 70], label: SD-WAN console}
    sec: {at: [500, 70], label: security console}
  links:
    - {br-pop: tunnel}
    - {pop-inet: inspected}
    - {sdc-br: manages}
    - {sec-pop: manages}
simulate:
  - caption: "A normal day: the SD-WAN edge sends web traffic into the tunnel; the other provider's PoP inspects it and sends it on. Each console shows its own half."
    send:
      - {path: [br, pop, inet], label: "web", color: "#2b8a3e"}
  - caption: "The tunnel between the halves fails. The edge's request goes in and nothing comes back."
    send:
      - {path: [br, pop], label: "web", color: "#e8590c", drop: "tunnel down"}
  - caption: "The SD-WAN console shows its underlay lines up; the security console shows its PoP healthy. Each half is green on its own screen."
    send:
      - {from: sdc, to: br, label: "lines up", color: "#1971c2"}
      - {from: sec, to: pop, label: "PoP healthy", color: "#1971c2"}
  - caption: "In the end you hold two tickets, one per provider, and the fault sits between them. That is the cost the comparison table calls 'each side can point at the other'."
    send:
      - {path: [br, pop], label: "web", color: "#e8590c", drop: "whose fault?"}
```

| | One provider for both halves | A provider per half |
|---|---|---|
| Policy | one place, one dialect | two places; flow definitions must agree (Mplify 117.1 §11.9) |
| A fault between the halves | one ticket | each side can point at the other |
| Choosing each half on its merits | no | yes |
| Leaving | everything moves at once | one half at a time |
| Who sees all your traffic | one company | two |

```quiz
question: "You buy SD-WAN from one provider and SASE from another. The SASE provider adds an application flow specification for a new ERP system that the SD-WAN's list doesn't have. What does Mplify 117.1 say must happen?"
choices:
  - text: "The SD-WAN's list has to gain a matching specification too, because the SASE's specifications must be a subset of the SD-WAN's"
    correct: true
    why: "§11.9 (CR11) makes the SASE list a subset, so both forward the ERP packets the same way. With two providers, someone has to order that change on the other side."
  - text: "Nothing: each service keeps its own list"
    why: "That is what the subset rule prevents: two halves sorting the same packets differently."
  - text: "The SD-WAN should send ERP traffic straight to the Internet"
    why: "Breakout in the SD-WAN is excluded when it carries SASE (§11.6): sessions leave through a SASE UNI."
```

## The questions

The six questions in `security-reading-zero-trust` were written for zero trust products. Applied to an
SD-WAN or SASE offer, they become seven.

### 1. Where are decisions made?

Path choice can be made on each edge from its own measurements, or centrally from all of them
(`wan-reading-overlay-control`). Security decisions can be made at the edge, in a PoP or both. Ask, for each
policy criterion you care about: which device applies it, from what information, how fast it reacts. Then
ask how the provider measures the paths, because MEF 70.2 defines the metrics but leaves the method open
(§9.12.2.9).

### 2. What happens when the controller or the PoP is gone?

Two different failures, two different answers. When the controller fails, traffic goes on and changes wait.
When the PoP fails, somebody must have chosen between two behaviors: **fail-closed**, where traffic that
can't be inspected stops, and **fail-open**, where it leaves uninspected.

```show
title: Two outages, four outcomes
text: Step through what users notice when the controller fails, and when the security point of presence fails.
simplifies: One branch, one controller, one PoP, one route to the Internet; fail-open and fail-closed are shown as alternatives the design must choose between.
stage:
  nodes:
    br: {at: [120, 250], label: branch edge}
    ctl: {at: [500, 70], label: controller}
    pop: {at: [500, 250], label: security PoP}
    inet: {at: [880, 250], label: Internet}
    hq: {at: [500, 430], label: head office}
  links:
    - {br-ctl: control}
    - {br-pop: tunnel}
    - {pop-inet: inspected}
    - {br-hq: tunnel}
    - {br-inet: breakout}
simulate:
  - caption: "The controller fails. Existing tunnels and routing between edges keep working, as in wan-overlay-mesh-controller; what stops is change: no new site, no new policy."
    send:
      - {from: br, to: ctl, label: "fetch config", drop: "unreachable"}
      - {path: [br, hq], label: "traffic", color: "#2b8a3e"}
  - caption: "The PoP fails, fail-closed. Web traffic has nowhere to be inspected, so it stops. Users lose the Internet; nothing uninspected leaves."
    send:
      - {path: [br, pop], label: "web", color: "#e8590c", drop: "PoP down"}
  - caption: "The PoP fails, fail-open. The edge sends web traffic straight out of its own broadband. Users keep working, without the PoP's inspection or its logs."
    send:
      - {path: [br, inet], label: "web, uninspected", color: "#1971c2"}
  - caption: "The choice is per traffic class and belongs in the contract and the design: which classes fail open, which fail closed, and who decides at the time."
    send:
      - {path: [br, hq], label: "internal apps", color: "#2b8a3e"}
```

Ask the provider to show both, not describe them. The `sse-pop-pop-outage` lab in the `sase-sse` module
builds the PoP case; `wan-overlay-mesh-controller` and Part 7 of `sdwan-network` build the controller case.

<details class="deeper"><summary>Going deeper: what "fail open for one class" looked like in the lab</summary>

In `sse-pop-pop-outage`, a watcher on the branch edge pings the PoP. After three missed answers it adds
one routing rule, `fwmark 0x10 lookup 10`: packets marked as the project-tracker class take table 10, out
of the branch's own broadband. In the recorded run the tracker answered (`saas=200`) and the news site
didn't (`news=000`, curl's code for no answer at all). The web server's log showed the request coming from
the branch's own address, `203.0.113.2`, instead of the PoP's: nobody inspected or logged it on the way.
That is what to ask a provider to demonstrate: which classes, how the edge decides the PoP is gone, how
long that takes, and what the logs show afterwards.

</details>

### 3. Which traffic never passes through the service?

Traffic between two hosts on the same LAN never reaches a UNI. Traffic between two servers in the same
data center or cloud network doesn't either. Internet traffic that breaks out locally skips most of the
SD-WAN's policy: MEF 70.2 applies only bandwidth, billing method and the security criterion to it
(§9.12.2.5, `R54`). And the standard sets forwarding requirements for unicast only (§7.16.1). Ask for the
list, then decide who protects what is on it. Segmentation inside a site stays your job.

### 4. Where is traffic decrypted, by whom, and where are the logs?

A web gateway that filters by URL usually decrypts Transport Layer Security (TLS) to do it
(`firewall-reading-next-generation`). Ask which categories are never decrypted, in which country the PoPs
that decrypt and the logs that record it are, how long logs are kept, and who at the provider can read them.

### 5. What exactly is promised, and how is it counted?

Ask for the values: availability per UNI, MTTR, the reporting period, what counts as an outage, what
counts as an exception, such as planned maintenance (MEF 70.2 §11.7–§11.8 require both sides to agree on
these). An availability figure means little until you know whether an outage starts when you open a
trouble ticket or when traffic stops, and whether planned maintenance is excluded. MEF 70.2 itself notes
that the outage definition is often based on trouble tickets rather than on the traffic.

Why would a standard leave the most important definition to the two parties? MEF 70.2 says the exact
definition is outside its scope, and that it can be refined by commercial considerations, such as
exceptions for events beyond the provider's control (§11.7). What it fixes instead is the arithmetic:
availability is the time that counts minus the outages, over the time that counts, with exceptions taken
out of both, and the agreed outage and exception definitions are the same for every UNI. That makes a
figure checkable once its definitions are written down, which is the job of the buyer.

```show
title: "99.9 % in a 30-day month, counted two ways"
text: One outage, the same contract figure, and two outage definitions. Step through the arithmetic.
simplifies: "One UNI, one reporting period of 30 days, one agreed maintenance window of 4 hours, one outage. The figures are this lesson's example arithmetic, not a provider's; MEF 70.2 gives the rules (exceptions excluded, outage defined by agreement)."
scene:
  type: table
  from: "MEF 70.2 §11.7 (R155 to R157); arithmetic in this lesson"
tables:
  month:
    columns: [line, minutes, how it was found]
    rows:
      - [the period, "43,200", 30 days x 1440 minutes]
      - [maintenance (exception), "240", agreed 4-hour window]
      - [time that counts, "42,960", "43,200 - 240"]
      - [99.9 % allows, "42.96", "0.1 % of 42,960"]
      - ["outage, by the traffic", "50", first lost packet to last]
      - ["outage, by the ticket", "30", ticket opened 20 min late]
simulate:
  - caption: "The period is 30 days, 43,200 minutes. The agreed maintenance window is an exception: it doesn't count as an outage or as service time."
    mark: {month: {the period: info, maintenance (exception): muted}}
  - caption: "That leaves 42,960 minutes that count. 99.9 % of them must be working, so the contract allows 0.1 %: about 43 minutes of outage."
    mark: {month: {the period: null, maintenance (exception): null, time that counts: info, 99.9 % allows: warn}}
  - caption: "The branch was down for 50 minutes, measured by the traffic. Counted that way, the objective is missed."
    mark: {month: {time that counts: null, "outage, by the traffic": bad}}
  - caption: "If the contract starts an outage when the ticket is opened, and the ticket was opened 20 minutes in, only 30 minutes count. Same outage, objective met."
    mark: {month: {"outage, by the traffic": null, "outage, by the ticket": ok}}
  - caption: "In the end the number in the contract decided nothing: the outage definition did. That is why §11.7 makes both sides agree on it."
    mark: {month: {"outage, by the traffic": bad, "outage, by the ticket": ok}}
```

```quiz
question: "Offer A promises 99.95 % with outages counted from the ticket. Offer B promises 99.9 % with outages counted from probe loss, maintenance excluded. Your branches lose service without anyone noticing at night. Which promise tells you more, and why?"
choices:
  - text: "Offer B: its outages start when the traffic stops, so a night outage nobody reports still counts"
    correct: true
    why: "A ticket-based clock never starts for an outage nobody reports. A lower figure on an honest clock can promise more."
  - text: "Offer A: 99.95 % is the higher number"
    why: "The number is only as good as the clock behind it. A night outage without a ticket counts as zero minutes for A."
  - text: "Neither: availability figures can't be compared"
    why: "They can, once you know the period, the exceptions and the outage definition. That's what to ask for."
```

### 6. Which of your requirements does the offer not cover?

MEF 70.2 leaves out tunnel construction, encryption strength, measurement method, multicast and more
(`sdwan-reading-mef`, "What MEF 70.2 leaves out"). Each omission is a place where the offer must answer
for itself. Mplify 117.1 even says that its ZTNA differs from the industry's generally accepted definition:
it covers all access between users, devices and applications, on premises too, where the common definition
is close to a remote-access replacement for a VPN (Appendix B). The same word in two offers may not mean
the same thing.

```quiz
question: "An offer lists 'SWG, WAF (web application firewall), FWaaS (firewall as a service)'. What does Mplify 117.1 suggest you ask for instead?"
choices:
  - text: "The individual security functions inside those packages, such as URL filtering, DNS filtering and malware detection"
    correct: true
    why: "Mplify 117.1 treats the functions as atomic building blocks that vendors combine into packages; asking in atoms makes offers comparable."
  - text: "A ranking of the vendor against its competitors"
    why: "A ranking says nothing about which functions your traffic will get."
  - text: "Nothing: the package names are defined by the standard"
    why: "They aren't. Mplify 117.1 even defines ZTNA differently from common market use."
```

### 7. How do you leave?

Mplify 119 (June 2025) observes that each vendor's SD-WAN uses its own mechanisms between its edges and its
manager, and that service providers end up running several vendors side by side. Two documents describe
partial ways out:

- RFC 10090 (*BGP Usage for Software-Defined WAN (SD-WAN) Overlay Networks*, November 2026) describes the
  Border Gateway Protocol (BGP) as a standard way to distribute information that may otherwise go through
  proprietary control planes, and notes that BGP needs extensions to do it. It is Informational, published
  for information rather than as a standard every product must implement ([RFC 10090 on the Internet
  Engineering Task Force's Datatracker](https://datatracker.ietf.org/doc/rfc10090/)), so following it is a
  product's choice, not a requirement.
- Mplify 119 defines a "universal" edge that can join other vendors' SD-WANs, at shared locations and only
  where no proprietary feature is needed.

Neither makes edges from two vendors interchangeable today. Ask instead:

- Can you export the policies and the intent in a documented format?
- Who owns the edges, the underlay contracts and the addresses? Lines bought by the provider may leave
  with the provider.
- Who holds the keys and certificates, and can you re-key without the provider?
- What does running two products side by side during a move cost, and does the contract allow it?

## After you sign: upgrades, backups and changes

Most of an SD-WAN's life is the days after the purchase: edges get new software, the controller gets
upgraded and must be recoverable, and policies change. Each is a job someone holds (the table above), and
each is a question to ask before you sign, because the answer is built into the product.

### Edge software upgrades

An edge is a small computer, and it runs software that needs updates. A common way to update such a device
safely is two copies of the system, called slots or images A and B. The open-source updater `rauc` (Robust Auto-Update Controller),
for example, writes the update only into the slot the device isn't running from, then has the bootloader start
the new slot; after the reboot the system confirms the boot was good, and if it wasn't, the bootloader can
fall back to the other slot. The old system stays whole until the new one has proved itself.

The same design runs on phones, and Android's documentation lists what it buys ([Android, "A/B (seamless)
system updates"](https://source.android.com/docs/core/ota/ab)):

- The update installs while the system keeps running, and the only downtime is the reboot into the updated
  partition.
- A failed write touches only the unused copy and can be retried.
- An update that installs but fails to boot sends the device back to the old partition, still usable.

Android's page describes the design as two sets of partitions (slots), so it needs room for both. For an
edge, those benefits translate directly into questions about how long a site is down and what happens when
an image is bad.

```show
title: An A/B upgrade on a site with one edge
text: Step through one edge's upgrade, and see when the site notices.
simplifies: "Two slots, one reboot; the download, the signature check and the configuration carried across left out. The alternative last step is a failed boot."
scene:
  type: lanes
  from: "RAUC documentation, Basic RAUC usage: Slots (target slot, boot slot, boot confirmation and fallback)"
  lanes: [{a: image A}, {b: image B}, {site: the site}]
  slots: [{run: before}, {inst: install}, {boot: reboot}, {chk: confirm}, {end: if it fails}]
simulate:
  - caption: "Before: the edge runs image A. Image B holds an older copy that isn't running."
    pins: {now: run}
    mark: {a.run: {text: running, tone: ok}, b.run: {text: idle, tone: muted}, site.run: {text: forwarding, tone: ok}}
  - caption: "Install: the updater writes the new software into B only, the slot not running. A keeps forwarding the whole time."
    pins: {now: inst}
    mark: {a.inst: {text: still running, tone: ok}, b.inst: {text: new image written, tone: info}, site.inst: {text: forwarding, tone: ok}}
  - caption: "Reboot into B. With one edge, this is the moment the site is cut off: nothing forwards while the edge starts."
    pins: {now: boot}
    mark: {b.boot: {text: booting, tone: warn}, site.boot: {text: "down, one edge", tone: bad}}
  - caption: "B comes up, its tunnels and routing return, and the system marks the boot good. The site forwards again, on the new image."
    pins: {now: chk}
    mark: {b.chk: {text: marked good, tone: ok}, site.chk: {text: forwarding, tone: ok}}
  - caption: "Had B failed to boot, the bootloader could start A again. In the end the site came back either way; the outage was the reboot, and only a second edge removes it."
    pins: {now: end}
    mark: {b.end: {text: failed boot, tone: bad}, a.end: {text: fallback to A, tone: warn}, site.end: {text: "back, old image", tone: warn}}
```

The reboot is the part a buyer feels. A site with one edge is cut off while it restarts; a site with two
edges (`sdwan-reading-design`, "Two edges at one site") can upgrade one at a time while the other forwards.
Ask:

- Does the edge keep the previous image and fall back by itself if the new one fails?
- Who chooses the maintenance window for each site, and is it written into the contract as an exception
  (question 5)?
- Can the provider upgrade a few edges first, and stop if they misbehave (staged rollout, below)?
- Can you refuse or delay an upgrade, and for how long is an old version supported?

### The controller's own upgrade

The controller gets upgraded too, and while it restarts the edges are **headless**: they have no
controller. A well-built SD-WAN keeps forwarding with what it last received, because tunnels and routing
run between the edges (`wan-reading-overlay-control`). You saw it in `sdwan-network`:

```show
title: "br4 while ctl's service is stopped"
text: The edge's agent and a ping across the overlay, from a run of sdwan-network with the controller's service stopped, as during an upgrade.
simplifies: One call of the agent's every-5-seconds loop shown; the ping's per-packet lines trimmed.
scene: {type: terminal, host: "br4 and pc4", prompt: "$", from: "sdwan-network Part 7, run on Dec 24"}
simulate:
  - caption: "br4's agent calls the controller, nothing answers, and it keeps the version it last applied."
    run:
      cmd: sdwan-agent status
      out: |
        agent: running; applied version: 1
        07:13:09 controller unreachable ([Errno 111] Connection refused): keeping version 1
      hl: {"keeping version 1": warn}
  - caption: "From pc4 behind br4, a ping to pc1 at branch 1: every packet comes back. Traffic never went through the controller."
    run:
      cmd: ping -c3 -W1 10.1.0.10
      out: |
        3 packets transmitted, 3 received, 0% packet loss, time 2003ms
      hl: {"0% packet loss": ok}
  - caption: "In the end nothing a user does broke. What waited was change: no new site, no new policy, no key change, until the controller came back."
    run:
      hl: {"3 received": ok}
```

That is the behavior to ask for, and to see in a trial. Ask also what a long controller outage breaks: in
`sdwan-network` the controller's own certificate is valid for 30 days, so something has to renew it; and ask
what an edge that reboots while the controller is gone comes back with.

### Controller backup and disaster recovery

The controller is the one place that knows the whole network. If its machine is lost, rebuilding it means
restoring what it knew (its state), and the lab's `sdwan-ctl` shows what that is: a handful of files.

```show
title: What a rebuilt sdwan-ctl needs back
text: The controller's files in sdwan-network, what each holds, and what happens to the edges if a rebuild comes up without it.
simplifies: "The lab's controller; a product keeps the same kinds of state in a database. The right column is read from the code of sdwan-ctl and sdwan-agent in the lab's configs."
scene:
  type: table
  from: "sdwan-network configs/ctl.sh (sdwan-ctl) and configs/edge-init.sh (sdwan-agent)"
tables:
  state:
    columns: [file on ctl, holds, rebuilt without it]
    rows:
      - ["ca.key, root.pem", the CA the edges trust, edges refuse the new ctl]
      - [devices.json, hashes of device secrets, every edge refused (401)]
      - ["published.yaml, version", what the edges run now, an old copy undoes changes]
      - [intent.yaml, the intent you edit, rewritten from records]
      - [keys.json, the edges' public keys, next report taken as new]
      - [tokens.json, one-time enrollment tokens, unused tokens lost]
simulate:
  - caption: "The certificate authority (CA): each agent checks the controller against its own copy of root.pem. A controller with a new CA fails that check on every edge."
    mark: {state: {"ca.key, root.pem": bad}}
  - caption: "devices.json: without it, every edge's device secret is unknown, and the controller answers 401. Each edge would need a new enrollment token."
    mark: {state: {"ca.key, root.pem": null, devices.json: bad}}
  - caption: "In both cases the agent logs 'controller unreachable', keeps the version it has, and goes on forwarding. The network is headless, not down."
    mark: {state: {"ca.key, root.pem": warn, devices.json: warn}}
  - caption: "published.yaml: the agent applies any configuration that differs from what it runs. A backup older than the last publish rolls every edge back to it on the edge's next call, at most 5 seconds later."
    mark: {state: {"ca.key, root.pem": null, devices.json: null, "published.yaml, version": bad}}
  - caption: "keys.json: a site with no registered key gets its next reported key accepted as a first key, so a lost file reopens a check meant for new edges."
    mark: {state: {"published.yaml, version": null, keys.json: warn}}
  - caption: "In the end two files decide whether the edges come back by themselves: the CA and the device secrets. Back them up, protect them like the keys they are, and test the restore."
    mark: {state: {keys.json: null, "ca.key, root.pem": ok, devices.json: ok, "published.yaml, version": ok}}
```

The questions follow from that table. Ask how the controller's state is backed up, how often, and where;
how long a rebuild takes and who does it; whether the edges re-attach to a rebuilt controller by
themselves; and whether the restored policy is the latest one or the last backup. In a managed service
these are the provider's jobs, and the answer belongs in the contract, with a restore test you can watch.

<details class="deeper"><summary>Going deeper: why the CA key is the hardest file</summary>

The edges in `sdwan-network` check the controller's certificate against the CA certificate each one keeps
(`/etc/sdwan/root.pem` on the edge). The controller's own certificate is short-lived (30 days) and is made
from the CA's key, so a rebuild can make a new one as long as the CA key survived. If the CA key is lost,
a new CA means a new root certificate on every edge, which is a visit, a script or a re-enrollment per
site: the very work zero-touch provisioning was meant to avoid. The same key is also the most dangerous
file to leak, because whoever holds it can make a controller the edges will believe
(`wan-reading-overlay-control`). Backed up, encrypted and held by few people: ask the provider which of
those is true for theirs.

</details>

### Staged policy rollout

`sdwan-ctl publish` with no site named hands the new version to every edge at once: each agent fetches it
within 5 seconds. That is fast, and it means a mistake reaches every site at once too. In `sdwan-network`'s
Part 8 it takes site names (`sdwan-ctl publish SITE…`) and `sdwan-ctl rollback SITE…`, the two pieces a
staged rollout needs.

The safer pattern is a **canary**, which Google's Site Reliability Engineering (SRE) Workbook defines as a
partial and time-limited deployment of a change, judged against the rest of the service, which stays
unchanged as the control. If the canary looks worse than the control, you roll it back before anyone else
gets it.

Why compare with a control running at the same moment, rather than with the same site yesterday? The
Workbook's chapter points out that time is one of the biggest sources of change in observed metrics; its
example is weekday versus weekend traffic. A before-and-after comparison can blame all of that drift on the
change; a control that lives through the same period shares it.

The chapter also wants the canary large enough, and run long enough, to be representative ([Google, *The
Site Reliability Workbook*, "Canarying Releases"](https://sre.google/workbook/canarying-releases/)). For an
SD-WAN, a canary site with real calls on it says more than a quiet one.

<details class="deeper"><summary>Going deeper: who wrote the canary chapter</summary>

"Canarying Releases" in Google's SRE Workbook was written by Alec Warner and Štěpán Davidovič.

</details>

```show
title: A policy change, canary first
text: The same change published to one site, then a region, then everyone, with a check between steps.
simplifies: "Three groups of sites from sdwan-network; how long to watch and what counts as worse are choices a team makes, not fixed values. sdwan-network's sdwan-ctl can publish to named sites (Part 8)."
scene:
  type: lanes
  from: "Google SRE Workbook, Canarying Releases; sdwan-network's sites"
  lanes: [{br1: br1 (canary)}, {rega: region a}, {regb: region b}]
  slots: [{pub: publish}, {watch: compare}, {wide: widen}, {all: everyone}]
simulate:
  - caption: "Publish the new version to br1 only. The rest of the network keeps the old one and becomes the control."
    pins: {now: pub}
    mark: {br1.pub: {text: new version, tone: info}, rega.pub: {text: old version, tone: muted}, regb.pub: {text: old version, tone: muted}}
  - caption: "Compare: br1's probes and users against the control's, over a time agreed in advance. If br1 is worse, roll back br1 alone and stop."
    pins: {now: watch}
    mark: {br1.watch: {text: probes vs control, tone: warn}, rega.watch: {text: control, tone: muted}, regb.watch: {text: control, tone: muted}}
  - caption: "br1 looks the same as the control, so widen: the rest of region a gets the change, and region b is the control now."
    pins: {now: wide}
    mark: {br1.wide: {text: new version, tone: ok}, rega.wide: {text: new version, tone: info}, regb.wide: {text: control, tone: muted}}
  - caption: "In the end every site runs the new version, and a mistake would have reached one site, not six."
    pins: {now: all}
    mark: {br1.all: {text: new version, tone: ok}, rega.all: {text: new version, tone: ok}, regb.all: {text: new version, tone: ok}}
```

Ask whether the product can publish to chosen sites first, whether it can roll one site back without the
others, and who decides to widen or stop. Planning, approving and rolling back a change on a live network
is its own craft, taught in `chg-reading-window` and the `ops-change` module.

```quiz
question: "A provider's controller is restored from last night's backup after a disk failure. Since then, this morning, you published a new breakout list. What happens when the restored controller's service starts?"
choices:
  - text: "The edges fetch last night's configuration, see it differs from what they run, and apply it: this morning's change is undone everywhere"
    correct: true
    why: "In sdwan-network the agent applies any configuration that differs from what it runs. Restoring an old state rolls the network back; publish the latest intent again before the edges call, or restore the latest copy."
  - text: "The edges keep this morning's version, because its version number is higher"
    why: "The lab's agent compares the configuration itself, not which number is higher. A product may differ: that is the question to ask."
  - text: "Nothing changes until someone publishes"
    why: "The restored state includes what was published last night, and the agents fetch it on their next call."
```

```quiz
question: "Every site has one edge. The provider wants to upgrade all 40 edges in one night. What is the best thing to ask for?"
choices:
  - text: "A few edges first, with fallback to the old image, then the rest in agreed windows per site once the first ones are fine"
    correct: true
    why: "A canary group catches a bad image before it reaches everyone, A/B fallback limits a failed boot, and the windows set when each site's reboot outage happens."
  - text: "All 40 at once, so the outage is over in one night"
    why: "A bad image would then be on 40 edges, and with one edge per site every site is cut off at the same time."
  - text: "No upgrades during the contract"
    why: "Edges need security fixes. The question is how they arrive, not whether."
```

## A worksheet

Turn the questions into a table you fill in for each offer. The middle column points at where the answer
belongs; the last at what makes it convincing.

| Question | Where the answer lives | Evidence that it's true |
|---|---|---|
| Which policy criteria are supported | MEF 70.2 Tables 5 and 6 | a policy you wrote, applied in a trial |
| How paths are measured | not in MEF 70.2; the provider's documentation | probe settings and a reaction time you measured |
| Controller outage behavior | the design documents | the controller stopped during a trial, traffic still flowing |
| PoP outage behavior, per class | the design and the contract | the PoP disabled in a trial |
| Traffic that bypasses the service | your own traffic study | a list, signed off by your security team |
| Decryption and logs | the contract and the privacy terms | the certificate a laptop sees, per category |
| Availability, MTTR, outage definition | MEF 70.2 §11.7–§11.8 values | the provider's past reports for those values |
| Upgrades, backup and rollout | the operations documents and the contract | an edge upgraded and a controller restored in a trial |
| Exit | the contract | an export you opened and read |

A trial on your own lines, with your own applications, answers more of this than any presentation. The labs
in this area are the same kind of trial, on a smaller scale: everything this lesson asks a provider to show,
you have done yourself.

```show
title: The worksheet's evidence, where you produced it
text: Four lines of the worksheet, and the lab in this area where you produced that evidence yourself.
simplifies: Four of the worksheet's nine lines; the lab names are the ones in this course.
scene:
  type: table
  from: "this lesson's worksheet; the labs named in the right column"
tables:
  evidence:
    columns: [worksheet line, evidence, you did it in]
    rows:
      - [paths measured, probe timestamps, paths-steer-stamp]
      - [controller outage, "ctl stopped, pings pass", sdwan-network Part 7]
      - [PoP outage per class, "one class open, rest closed", sse-pop-pop-outage]
      - [policy criteria, a policy applied, sdwan-network Part 5]
simulate:
  - caption: "How paths are measured: in paths-steer-stamp you read the four timestamps a probe carries. Ask a provider for the same detail."
    mark: {evidence: {paths measured: info}}
  - caption: "Controller outage: in sdwan-network you stopped the controller and watched the pings carry on."
    mark: {evidence: {paths measured: null, controller outage: info}}
  - caption: "PoP outage: in sse-pop-pop-outage one class failed open and the rest failed closed, and the web server's log showed who saw the request."
    mark: {evidence: {controller outage: null, PoP outage per class: info}}
  - caption: "A policy: in sdwan-network voice took the private line by a policy you read in the intent. In the end every line is something to see in a trial, not to read in a brochure."
    mark: {evidence: {paths measured: ok, controller outage: ok, PoP outage per class: ok, policy criteria: ok}}
```

```quiz
question: "Which is the strongest evidence for the worksheet's line 'controller outage behavior'?"
choices:
  - text: "During your trial, the provider stops the controller and your own test traffic keeps flowing between two of your sites"
    correct: true
    why: "Behavior you watched, on your lines, with your traffic, is what the worksheet's last column asks for."
  - text: "A design document that says edges are resilient"
    why: "That is where the answer lives, not evidence that it is true."
  - text: "A reference customer who never had a controller outage"
    why: "No outage means the behavior was never tested."
```

## Security lens

- **The provider becomes part of your attack surface.** Its controller, portal and staff can change your
  policy; ask who can log in, with what authentication, and how changes are logged and shown to you.
- **Concentration cuts both ways.** One provider for the network and security gives one policy and one
  place to fail. Two give two policies to keep in step and two companies that see your traffic.
- **The bootstrap secret (what a new edge is given to prove itself, such as a one-time token) and the device certificates are yours to protect** even in a managed service
  (`wan-reading-overlay-control`). Ask how a new edge proves it belongs to you.
- **A controller backup is a key store.** It holds the CA key and the device secrets; protect the backup as
  you protect the controller.
- **Fail-open is a security decision.** Make it per class, in writing, before the outage, not on the phone
  during one.

## Summary

- An offer should state a value for every service attribute: underlays, flow specifications, policies,
  zones, breakout, and the availability and repair objectives.
- Managed, co-managed and do-it-yourself differ in who holds each job, not in the technology. Decide row by
  row which jobs your team does well.
- One provider for both halves gives one policy and one ticket. A provider per half lets you choose and
  leave one half at a time, but flow definitions must agree, and in a fault
  between the halves each side can point at the other.
- Losing the controller stops changes, not traffic. Losing the PoP forces a choice per class between
  fail-open and fail-closed, made before the outage.
- An availability figure means little until the outage definition, the exceptions and the reporting period
  are written down.
- Some traffic never passes through the service, such as traffic inside a LAN, and locally broken-out
  traffic skips most of the policy.
- Edge upgrades, the controller's backup and staged policy rollout are questions to ask before you sign.
- The strongest evidence for any answer is behavior you watched in a trial, on your own lines.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Co-managed | The provider runs the edges and the controller; you write the policies through its portal | Who does the work: managed, co-managed, do-it-yourself |
| Point of presence (PoP) | A provider's site where traffic is inspected | One provider or several |
| Fail-open | When the PoP is gone, traffic leaves without inspection | 2. What happens when the controller or the PoP is gone? |
| Fail-closed | When the PoP is gone, traffic that can't be inspected stops | 2. What happens when the controller or the PoP is gone? |
| Outage definition | The agreed rule for when an outage starts and ends | 5. What exactly is promised, and how is it counted? |
| Exception | Time agreed not to count, such as planned maintenance | 5. What exactly is promised, and how is it counted? |
| A/B update | Writing new software into the copy the device isn't running, with the old copy kept as a fallback | Edge software upgrades |
| Headless edge | An edge without its controller, forwarding with what it last received | The controller's own upgrade |
| Canary | A partial, time-limited deployment of a change, judged against an unchanged control | Staged policy rollout |

## Check your understanding

1. An offer promises "99.99 % availability". What two things must you know before that number means
   anything?

   <details class="deeper"><summary>Answer</summary>

   What counts as an outage (when it starts and ends, for example a trouble ticket or measured traffic) and
   what is excluded as an exception (such as planned maintenance), both over a stated reporting period. MEF
   70.2 §11.7 requires the two sides to agree on both.

   </details>

2. You buy SD-WAN from one provider and the web gateway from another. Name one thing the two must keep in
   step, and why.

   <details class="deeper"><summary>Answer</summary>

   The application flow definitions: Mplify 117.1 requires the SASE's application flow specifications to be
   a subset of the SD-WAN's (§11.9), so both handle the same packets the same way. Breakout is another: the
   SD-WAN's policies may not break out to the Internet; sessions leave through the SASE (§11.6).

   </details>

3. Which traffic never passes through an SD-WAN service, and who protects it?

   <details class="deeper"><summary>Answer</summary>

   Traffic within a LAN or a data center, which never reaches a UNI. Locally broken-out Internet traffic
   passes the edge but skips most of the SD-WAN's policy. Your own segmentation and security protect what
   the service doesn't see.

   </details>

4. Why is "can you export the intent?" a better exit question than "is your product interoperable?"

   <details class="deeper"><summary>Answer</summary>

   Each vendor's edges talk to each other and to their manager in their own way; RFC 10090 and Mplify 119
   describe only partial standard ways. An exported intent and policy, in a documented format, is what you
   rebuild the network from, whichever product comes next.

   </details>

5. A controller is rebuilt from a backup that has everything except the CA key. What do the edges do, and
   what work is left?

   <details class="deeper"><summary>Answer</summary>

   They refuse the new controller's certificate, keep their last configuration and go on forwarding:
   headless, not down. Every edge then needs the new CA certificate, site by site, before it takes a
   change again.

   </details>

```quiz
question: "The controller of a managed SD-WAN is unreachable for an hour. What should a well-designed service still do?"
choices:
  - text: "Keep forwarding over existing tunnels with the last configuration, while changes wait"
    correct: true
    why: "Tunnels and routing run between the edges; an edge without its controller keeps what it has (wan-reading-overlay-control)."
  - text: "Remove its tunnels until the controller returns"
    why: "No answer from the controller isn't an instruction; removing configuration would turn a control outage into a network outage."
  - text: "Switch every flow to local Internet breakout"
    why: "That would bypass policy and inspection; the controller's absence doesn't change the policy the edges already have."
```

## Where you'll see this

- `sdwan-reading-mef`: the attribute list an offer should fill in.
- `wan-reading-overlay-control`: headless edges and the bootstrap secret.
- `wan-overlay-mesh-controller`: the controller stopped while traffic goes on.
- `sdwan-network`: the intent file, the controller's state, and Part 7's headless edges.
- `sse-pop-pop-outage`: the PoP fails, one class open and the rest closed.
- `security-reading-zero-trust`: the original questions and the candid costs.
- `firewall-reading-next-generation`: what TLS decryption costs, and what never needs it.
- `sdwan-reading-design`: the design questions the provider should answer, and two edges at one site.
- `sdwan-dual-edge`: two edges at one site, one upgraded while the other forwards.
- `chg-reading-window` and the `ops-change` module: planning a change, the window, and rolling back.

## Reference

- MEF 70.2, [*SD-WAN Service Attributes and Service Framework*](https://www.mplify.net/resources/mef-70-2-sd-wan-service-attributes-and-service-framework/) (October 2023): §6 and §6.2 (provider and underlays, portal and API), §7.1 (how values are agreed, and that a selection may be changeable during the service), §7.3 (opaque provider network), §7.16.1 (unicast only), §9.12.2.5 (breakout, `R54`), §9.12.2.9 (measurement left open), §11.7–§11.8 (availability, MTTR, exceptions such as maintenance, `R155`–`R157`, outages often defined by trouble tickets, the exact definition out of scope and refinable for events beyond the provider's control), §13 (metrics)
- Mplify 117.1, [*SASE Service Attributes and Service Framework Revision*](https://www.mplify.net/resources/mplify-117-1-sase-service-attributes-and-service-framework-revision/) (June 2025; [PDF](https://www.mplify.net/wp-content/uploads/Mplify-117.1.pdf)): §6 (scope, requirements on the provider), §7 and §7.9 (where functions sit, security functions), §9.6 (functions as building blocks), §11 (SD-WAN under SASE, `R152`; §11.5 full mesh, §11.6 no Internet breakout, §11.9 flow specifications a subset, `CR11`), Appendix A (deployment examples), Appendix B (ZTNA, and how it differs from the industry's definition). This lesson paraphrases it; Mplify asks that any reproduction carry "Reproduced with permission of Mplify Alliance."
- Mplify 119, [*Universal SD-WAN Edge Implementation Agreement*](https://www.mplify.net/resources/mplify-119-universal-sd-wan-edge-implementation-agreement/) (June 2025): Abstract and §6 (vendor-proprietary edges, a universal edge at shared locations)
- [RFC 10090](https://datatracker.ietf.org/doc/rfc10090/): *BGP Usage for Software-Defined WAN (SD-WAN) Overlay Networks*, Abstract (proprietary control planes, BGP extensions needed); its [Datatracker page](https://datatracker.ietf.org/doc/rfc10090/) for its Informational status
- NIST SP 800-215, [*Guide to a Secure Enterprise Network Landscape*](https://csrc.nist.gov/pubs/sp/800/215/final) (November 2022): "Requirements for an Integrated Security Services Architecture for SD-WAN" (p. 26: SASE coined by Gartner in 2019, PoPs, services not new but delivered as one package)
- RAUC, [*Basic RAUC usage*](https://rauc.readthedocs.io/en/latest/basic.html): Slots (target slot selection: only inactive slots; boot slot selection; boot confirmation and fallback)
- Google, [*The Site Reliability Workbook*, "Canarying Releases"](https://sre.google/workbook/canarying-releases/): a canary as a partial, time-limited deployment judged against an unchanged control; roll back when it diverges (Alec Warner and Štěpán Davidovič): also why a concurrent control beats a before-and-after comparison, and a representative canary
- Android Open Source Project, [*A/B (seamless) system updates*](https://source.android.com/docs/core/ota/ab): updates while running, downtime only at the reboot, fallback to the old partition after a failed boot
- The lab's own code: `labs/sdwan-operations/network/configs/ctl.sh` (`sdwan-ctl`: intent, state files, publish to every edge) and `configs/edge-init.sh` (`sdwan-agent`: applies any differing configuration, keeps its version when the controller can't be reached)
