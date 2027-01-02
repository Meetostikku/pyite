# The SD-WAN service on paper: MEF 70.2's service attributes

## Introduction

**The problem.** A company that buys a Software-Defined Wide Area Network (SD-WAN) service and the provider that sells it
have to agree on what was bought. "Voice goes the best way" is not something either side can check. "Voice
from the staff zone at branch 1 may use the Internet only if encrypted, and must leave a path whose one-way
mean delay passes 12 ms" is. The MEF Forum (now the Mplify Alliance) wrote down that second kind of
sentence in MEF 70.2, *SD-WAN Service Attributes and Service Framework* (October 2023).

Without shared words, two offers can't be laid side by side. Shared terms are the benefit MEF stressed when
it announced the first version of the standard, MEF 70, in 2019.

**Where it came from.** MEF published the first version, MEF 70, on 21 August 2019, and announced
it as the industry's first global standard defining an SD-WAN service. The announcement framed the problem
as one of shared terms for buying, selling, assessing and delivering the service, and named the member
companies that worked on it, among them Cisco, Fujitsu, Nokia's Nuage Networks, Silver Peak and Verizon
([MEF, 21 August 2019](https://www.mplify.net/news/mef-publishes-industrys-first-sd-wan-standard/)). MEF
70.1 followed in November 2021, and MEF 70.2 replaced it two years later ([MEF 70.2 §2 and its
references](https://www.mplify.net/wp-content/uploads/MEF-70.2.pdf)). What MEF 70.2 changed is told in
"Going deeper" folds in the parts that teach each changed item.

**The organization.** The MEF Forum made its name standardizing Carrier Ethernet, and after more
than two decades as MEF it took the name Mplify Alliance in June 2025 ([Mplify, 24 June
2025](https://www.mplify.net/news/mplify-emerges-as-new-brand-for-mef-reflects-bold-vision-for-the-ai-driven-digital-economy)).
That history shows in the method. MEF 70.2 says an SD-WAN service shares many attributes with a MEF IP
Service and derives many of its sections from MEF 61.1, the IP Service Attributes standard (§7.16), and it
adapts some of its terms from MEF 10.4 for Ethernet and MEF 61.1 for IP (§3). Appendix E of MEF 70.2 names
the eight contributors who asked to be listed.

**Where it's used today.** A company can run an SD-WAN product itself, or buy SD-WAN as a service: the
deployment MEF 70.2 describes, an agreement between an SD-WAN Subscriber and an SD-WAN Service Provider
(§7.1). Mplify 119 (June 2025) notes that many service providers run several SD-WAN vendors' products,
each using its own mechanisms between edges and manager ([Mplify
119](https://www.mplify.net/resources/mplify-119-universal-sd-wan-edge-implementation-agreement/), §6).
That is where a vendor-neutral list of attributes earns its keep: the words in this lesson describe the
service, whichever product sits underneath.

**Where this lesson fits.** This is the first lesson of the SD-WAN area's last module, Designing and
running an SD-WAN. It is about the **service attributes**: the items a buyer and a seller fill in. It walks each one
through the network of `sdwan-network`, this module's whole-network lab, which comes after the readings. You
don't need to have run it. It has six sites (`hq`, `hub2`, `br1` to `br4`), two regions and three
transports: `mpls`, `inet` and a Long-Term Evolution (LTE) mobile backup, `lte`. It also has a guest
segment, a voice class and local breakout (Internet traffic leaving straight from the branch) to a SaaS
(Software as a Service) app. The controller `sdwan-ctl` builds all of it from one intent file. The lab
doesn't run a MEF service; mapping it onto one is the exercise.

The next readings build on these words: `sdwan-reading-design` turns them into design choices, among them
the Border Gateway Protocol (BGP) account of SD-WAN overlays in RFC 10090 ([RFC
10090](https://datatracker.ietf.org/doc/rfc10090/)), and `sdwan-reading-buying` turns what MEF 70.2 leaves
out into questions for an offer. The labs `sdwan-network`, `sdwan-dual-edge` and `sdwan-troubleshooting`
follow.

## Before you start

- `wan-reading-overlay-scale`: MEF 70.2's words for the parts of an SD-WAN. An SD-WAN Edge is the device at
  a site. An Underlay Connectivity Service (UCS) is a transport it uses. A Tunnel Virtual Connection (TVC)
  is a point-to-point tunnel between two edges, and a Path is one TVC or a chain of them. A Virtual Topology
  says which ends of the service may reach which, not which tunnels exist. This lesson goes one level down from those parts.
- The basics of the Border Gateway Protocol (BGP), and of a virtual routing and forwarding (VRF) table,
  which keeps one group of hosts' routes apart from another's. The lab's edges use both.

## What a service attribute is

A service attribute is one piece of information that the **Subscriber** (the buyer) and the **Service
Provider** (the seller) agree on, and that describes some part of how the service behaves (MEF 70.2 §7.1).
The standard lists ways the value can be reached: the provider imposes it, the subscriber picks from the
provider's options, the subscriber asks and the provider accepts, or the two negotiate. Price is
outside the standard.

Two rules shape everything else:

- **Attributes describe what the subscriber can see, not how it is built.** The standard says outright
  that they don't constrain how the provider implements the service. WireGuard or Internet Protocol Security (IPsec), one controller or
  ten: not an attribute.
- **The provider's side can be a black box.** MEF calls everything between the subscriber's sites the
  Service Provider Network: underlays, tunnels, edges, controllers, orchestrators. The subscriber may see
  none of it (§7.3), and the provider may own none, some or all of the underlay services; some may be the
  subscriber's own contracts (§6).

The second rule is why the attributes exist. If you can't look inside, you need the outside written down.
The lab's intent file mixes both kinds of line, and sorting them is the quickest way to feel the rule.

This has a consequence. Describing only what the subscriber experiences leaves the provider free to
choose and change its technology, its vendor and its tunnel layout without reopening the contract; the
standard says outright that attributes constrain neither the provider's implementation nor the
subscriber's own network (§7.1). For the subscriber, it follows that whatever isn't an attribute is
something it can't hold the provider to.

The service itself is an older idea. MEF 70.2 says an SD-WAN service gives the subscriber the logical
construct of a Virtual Private Routed Network (§6). Request for Comments (RFC) 2764 defined that term in
2000 as the emulation of a multi-site wide area routed network using Internet Protocol (IP) facilities ([RFC
2764 §5.1](https://www.rfc-editor.org/rfc/rfc2764.html#section-5.1)). What MEF 70.2 adds is several,
possibly disparate underlays under one service, with a path chosen dynamically for each application flow
(§6, §6.2).

<details class="deeper"><summary>Going deeper: where the term Virtual Private Routed Network comes from</summary>

RFC 2764, the source of the term Virtual Private Routed Network, dates from February 2000; its authors
came from Nortel Networks, Telia Finland and Lucent Technologies.

</details>

The card below uses two names early: the UNI is the point where the subscriber's network meets the service
(next section), and a UCS End Point is where an edge attaches to an underlay (two sections on).

```show
title: Which lines of the lab's intent belong in a contract
text: Step through seven lines of sdwan-network's intent file and sort them into what the subscriber sees and how the provider builds it.
simplifies: Seven of the intent's lines; the sorting follows MEF 70.2 §7.1 and §7.6 (Edges and TVCs carry no attributes).
scene:
  type: table
  from: "sdwan-network, /etc/sdwan/intent.yaml on ctl (configs/ctl.sh)"
tables:
  "intent.yaml":
    columns: [line, "in a MEF contract?"]
    rows:
      - ["sites.br1.lan: 10.1.0.0/24", "?"]
      - ["policies.voice.match", "?"]
      - ["breakout.sites", "?"]
      - ["transports.lte.backup: true", "?"]
      - ["topology: regional", "?"]
      - ["sites.br1.as: 65101", "?"]
      - ["transports.mpls.letter: m", "?"]
simulate:
  - caption: "The first four lines change what pc1 and its colleagues can see: which addresses are theirs, how a call is sorted, where SaaS traffic leaves, which line is held back for emergencies. Each has an attribute."
    tables:
      "intent.yaml":
        set:
          - ["sites.br1.lan: 10.1.0.0/24", "yes: a zone, UNI addressing"]
          - ["policies.voice.match", "yes: a flow specification"]
          - ["breakout.sites", "yes: UCS End Point Breakout"]
          - ["transports.lte.backup: true", "yes: UCS End Point Backup"]
    mark: {"intent.yaml": {"sites.br1.lan: 10.1.0.0/24": ok, "policies.voice.match": ok, "breakout.sites": ok, "transports.lte.backup: true": ok}}
  - caption: "The last three say how the provider builds it: which sites get tunnels to which, the AS numbers its BGP uses inside, the letters in tunnel names. Tunnels and edges have no attributes."
    tables:
      "intent.yaml":
        set:
          - ["topology: regional", "no: the tunnels (TVCs)"]
          - ["sites.br1.as: 65101", "no: the provider's own BGP"]
          - ["transports.mpls.letter: m", "no: tunnel naming"]
    mark: {"intent.yaml": {"topology: regional": muted, "sites.br1.as: 65101": muted, "transports.mpls.letter: m": muted}}
  - caption: "In the end four of the seven lines would be written into the contract. The other three are the provider's to change, because attributes don't constrain how it builds the service."
```

```quiz
question: "The provider wants to change sdwan-network from `topology: regional` to `full-mesh`. Under MEF 70.2, does the subscriber's contract have to change?"
choices:
  - text: "No: the topology of the tunnels has no attribute, so the contract says nothing about it"
    correct: true
    why: "TVCs and edges carry no attributes (§7.6, §7.10). As long as every agreed attribute still holds, how the tunnels are laid out is the provider's choice."
  - text: "Yes: it changes the List of Virtual Topologies"
    why: "A Virtual Topology says which End Points may reach which, not which tunnels exist. A full mesh of tunnels and a regional design give every site the same reachability."
  - text: "Yes: every change to the intent file is a change to the service"
    why: "The intent holds both kinds of line. The AS numbers and the tunnel layout are inside the black box; only lines the subscriber can see map to attributes."
```

## Where the provider's job starts: the UNI

The **SD-WAN User Network Interface (UNI)** is the demarcation point: the subscriber is responsible on one
side, the provider on the other (§7.4). A packet crossing it from the subscriber is an *Ingress* IP Packet;
one crossing toward the subscriber is an *Egress* IP Packet. MEF uses ingress and egress only at the UNI,
never for the underlay ports, to avoid the confusion the two words usually cause. Service performance is
defined from UNI to UNI.

Why fix a single point so carefully? Think of a call that sounds bad. The subscriber's switch, the edge,
the providers' lines and the far site's local network all touched it, and without an agreed line nobody can say
whose problem it is. MEF 70.2 gives two reasons for pinning the UNI down as a reference point rather than
a cable: it is where the provider's responsibility starts, and it is where every performance number begins
and ends (§7.4). It also requires each UNI to belong to exactly one subscriber and one service provider
(requirements R1 and R2), so every demarcation has a single party on each side.

In `sdwan-network`, the UNI of branch 1 is the link between `br1` and its local area network (LAN) `10.1.0.0/24`: `br1`'s `eth1`.
Everything on the LAN side (`pc1`) is the subscriber's; `br1`, its tunnels and the providers are the
Service Provider Network. An edge can have several UNIs, and MEF gives guest Wi-Fi on its own port as an
example (§7.8). That is `br1`'s `eth4`, the guest LAN `10.101.0.0/24` with `g1` on it; `br2` has the same on
its `eth4`.

Why give one edge several UNIs at all? MEF 70.2 names convenience (one port per floor, say) and keeping
traffic apart (guest Wi-Fi on one port, the corporate router on another), and points out the benefit that
makes the second worthwhile: policies are assigned per ingress UNI, so the same kind of traffic from the
same zone can get a different policy at each port (§7.8).

```mermaid
flowchart LR
  subgraph sub1[Subscriber: branch 1]
    pc1[pc1] --- u1
    g1[g1 guest] --- u2
  end
  subgraph sp[Service Provider Network]
    u1([UNI br1-staff<br/>eth1]) --- e1[SD-WAN Edge br1]
    u2([UNI br1-guest<br/>eth4]) --- e1
    e1 --- m[(UCS: private WAN)]
    e1 --- i1[(UCS: br1 broadband)]
    e2[SD-WAN Edge hq] --- m
    e2 --- i0[(UCS: hq broadband)]
    e2 --- l0[(UCS: hq LTE, backup)]
    i1 -. Internet .- i0
    h2[hub2: no UNI] --- m
  end
  e2 --- u0([UNI hq-lan<br/>eth1])
  subgraph sub0[Subscriber: head office]
    u0 --- srv[srv]
  end
```

`hub2` has no LAN, so it has no UNI. In MEF terms it carries no service attributes and need not be visible to the subscriber
(§7.6): a part of the provider network that carries traffic between UNIs.

```show
title: Two UNIs per packet, and none at hub2
text: Step through two packets to srv and see where each crosses the line between subscriber and provider.
simplifies: One tunnel per hop is drawn; the paths are the ones traceroute showed in sdwan-network's run on Dec 24 (pc3's in the other direction).
stage:
  nodes:
    pc1: {at: [60, 20], kind: host, label: pc1}
    g1: {at: [60, 300], kind: host, label: g1 guest}
    br1: {at: [320, 160], label: br1}
    hq: {at: [640, 160], label: hq}
    srv: {at: [920, 160], kind: host, label: srv}
    pc3: {at: [60, 440], kind: host, label: pc3}
    br3: {at: [320, 440], label: br3}
    hub2: {at: [640, 440], label: hub2}
  links:
    - pc1-br1
    - g1-br1
    - {br1-hq: tunnels}
    - hq-srv
    - pc3-br3
    - {br3-hub2: tunnel}
    - {hub2-hq: tunnels}
start:
  ports:
    br1:pc1: {text: UNI br1-staff, tone: info}
    br1:g1: {text: UNI br1-guest, tone: info}
    hq:srv: {text: UNI hq-lan, tone: info}
    br3:pc3: {text: UNI br3-staff, tone: info}
simulate:
  - caption: "pc1 sends to srv. At br1's eth1 the packet crosses UNI br1-staff from the subscriber's side: an Ingress IP Packet. From here on it is the provider's."
    send:
      - {path: [pc1, br1], label: ingress, color: "#1c7ed6"}
  - caption: "Inside the provider network: br1, a tunnel, hq. None of these is a UNI, and none carries attributes."
    send:
      - {path: [br1, hq], label: provider's, color: "#868e96"}
  - caption: "At hq's eth1 it crosses UNI hq-lan toward srv: an Egress IP Packet. Delay and loss in a contract are measured between these two UNIs."
    send:
      - {path: [hq, srv], label: egress, color: "#2b8a3e"}
  - caption: "pc3's packet to srv enters at UNI br3-staff and crosses hub2 and hq. hub2 has no LAN, so no UNI: it is part of the provider network, not of the contract."
    send:
      - {path: [pc3, br3, hub2, hq, srv], label: "→ srv", color: "#e8590c"}
  - caption: "In the end every packet between two sites crosses exactly two UNIs, one in and one out. sdwan-network has seven: hq-lan, br1-staff, br1-guest, br2-staff, br2-guest, br3-staff, br4-staff."
```

```quiz
question: "pc3 pings srv. The packet crosses br3, hub2 and hq. Where does MEF 70.2 measure the packet's one-way delay?"
choices:
  - text: "From UNI br3-staff (where it enters) to UNI hq-lan (where it leaves)"
    correct: true
    why: "Performance is defined UNI to UNI, so it includes br3's and hq's own LAN-side links and everything between."
  - text: "Over each tunnel separately: br3 to hub2, then hub2 to hq"
    why: "Tunnels are TVCs, inside the provider network. The subscriber can't see them, so the contract can't be written in their terms."
  - text: "From br3 to hub2 only, because hub2 is the region's hub"
    why: "hub2 has no UNI. It is a part of the provider network that carries traffic between UNIs; no measurement starts or ends there."
```

## Four objects carry attributes, two don't

A MEF SD-WAN service is exactly one **SD-WAN Virtual Connection (SWVC)**, the service as the subscriber
sees it: it takes packets in at ingress UNIs and delivers them to egress UNIs, or to the Internet (§7.6,
§7.9). The objects with attributes are:

| Object | How many | What its attributes say |
|---|---|---|
| SWVC | one per service | the service-wide lists: End Points, underlays, zones, topologies, policies, flow specifications, rate limiters, time intervals |
| SWVC End Point | one per UNI | which UNI, which UCS End Points it can use, which policy applies to which flow there, network address translation (NAT) for Internet traffic |
| SD-WAN UNI | one per demarcation | identifier, layer 2 interface, frame size, addressing, routing protocols, availability and repair objectives |
| UCS, UCS UNI, UCS End Point | one per underlay service and attachment | public or private, how it is billed, backup or not, breakout allowed or not |

A **UCS End Point** is the attachment of one edge to one underlay, so this lesson also calls it an underlay
attachment.

The SD-WAN Edge and the TVCs have **no attributes** (§7.6, §7.10). How many tunnels exist, when they are
built and whether they last are the provider's business, and a policy can't name a tunnel. That is a
deliberate line: the subscriber states what flows need; the provider decides which tunnels deliver it.

MEF 70.2 is careful even with the word. "Tunnel" in Tunnel Virtual Connection doesn't imply any particular
implementation, only a point-to-point forwarding relationship with two well-defined ends (§7.10). The
standard lists why a provider might run several TVCs between the same two edges:

- over different underlays, for resilience or extra bandwidth
- over one underlay with different performance or security, such as one encrypted and one not

It also notes the properties a TVC still has without attributes: each edge sees it as a single routing hop,
and its measured performance is one of the things that decide whether a flow uses it.

What the subscriber gives up by not naming tunnels is control over them. What it gains is a contract that
survives the provider redesigning them, as the first quiz of this lesson showed.

```show
title: The objects of sdwan-network's service, as a tree
text: Step through the objects that carry attributes, from the one SWVC down to the underlay attachments, and the two that don't.
simplifies: Three of the seven End Points are drawn in full; br2's two and br3's and br4's are folded into one line.
scene:
  type: tree
  layout: outline
  from: "sdwan-network, intent.yaml and lab.yaml (sites, LANs, transports)"
  nodes:
    - {id: swvc, label: "SWVC lab-wan"}
    - {id: ep-b1s, parent: swvc, label: "End Point br1-staff"}
    - {id: uni-b1s, parent: ep-b1s, label: "UNI: br1 eth1"}
    - {id: ucs-b1s, parent: ep-b1s, label: "UCS EPs: mpls, inet-br1"}
    - {id: ep-b1g, parent: swvc, label: "End Point br1-guest"}
    - {id: uni-b1g, parent: ep-b1g, label: "UNI: br1 eth4"}
    - {id: ucs-b1g, parent: ep-b1g, label: "UCS EPs: mpls, inet-br1"}
    - {id: ep-hq, parent: swvc, label: "End Point hq-lan"}
    - {id: uni-hq, parent: ep-hq, label: "UNI: hq eth1"}
    - {id: ucs-hq, parent: ep-hq, label: "UCS EPs: mpls, inet, lte"}
    - {id: more, parent: swvc, label: "4 more End Points"}
    - {id: spn, label: "no attributes", hidden: true}
    - {id: edge, parent: spn, label: "Edge br1", hidden: true}
    - {id: tvc, parent: spn, label: "TVC wgm-hq", hidden: true}
simulate:
  - caption: "One SWVC for the whole company, lab-wan: the service as the subscriber sees it. Its service-wide lists sit on this node."
    mark: {swvc: info}
  - caption: "One SWVC End Point per UNI: seven in the lab. br1 has two UNIs, staff on eth1 and guests on eth4, so it has two End Points."
    mark: {ep-b1s: ok, ep-b1g: ok, ep-hq: ok}
  - caption: "Each End Point lists the underlay attachments it may use. Both of br1's list the same two: R102 says End Points on one edge share the whole list. The lab keeps guests off mpls; MEF would say that in a policy, not with a shorter list."
    mark: {ucs-b1s: warn, ucs-b1g: warn}
  - caption: "br1 itself and its tunnel wgm-hq have no attributes. In the end every value of the contract hangs from the SWVC, its End Points, the UNIs and the underlays."
    add: [spn, edge, tvc]
    mark: {spn: muted, edge: muted, tvc: muted}
```

```quiz
question: "In `sdwan-network` guest traffic never uses the private WAN. Could the contract say so by listing only `inet-br1` in End Point `br1-guest`'s UCS End Points, and `mpls` as well in `br1-staff`'s?"
choices:
  - text: "No: two End Points on one edge must list the same UCS End Points (R102); the restriction belongs in a policy"
    correct: true
    why: "MEF 70.2 says every UNI on an edge can use every underlay attachment of that edge, and any restriction is written as policy. Here that needs a provider-defined criterion, because PUBLIC-PRIVATE has no Public-only value."
  - text: "Yes: each End Point picks its own underlays"
    why: "The lists of two End Points are either identical (same edge) or share nothing (different edges). A shorter list for one UNI on the same edge breaks R102."
  - text: "No: guests can't have their own End Point at all"
    why: "They can and do: br1-guest is its own UNI on eth4, so it has its own SWVC End Point, with the same underlay list as br1-staff."
```

## The service-wide lists (the SWVC)

Here is the SWVC of `sdwan-network` written as MEF 70.2 would have it. The values are this lesson's
example, built from the lab's intent and addresses; MEF gives the structure (Table 4).

| SWVC attribute | Example value for the lab |
|---|---|
| Identifier | `lab-wan` |
| List of End Points | `hq-lan`, `br1-staff`, `br1-guest`, `br2-staff`, `br2-guest`, `br3-staff`, `br4-staff` |
| List of UCSs | `mpls` (private); one Internet access per site with broadband: `inet-hq`, `inet-hub2`, `inet-br1` … `inet-br4`; one per LTE line: `lte-hq`, `lte-hub2`, `lte-br2`, `lte-br4` |
| Reserved Prefixes | the provider's own addresses inside the subscriber's range, if any; none here |
| List of Zones | `staff`: `10.0.0.0/24`…`10.4.0.0/24`; `guest`: `10.101.0.0/24`, `10.102.0.0/24` |
| List of Virtual Topologies | empty: the built-in `Swvc` (every End Point to every other) is enough |
| Performance Time Intervals | how long metrics are evaluated over, the packet spacing for delay variation, and the window over which BANDWIDTH measures the rate |
| Reporting Periods | a start time and a period length, for the availability and repair objectives |
| List of Rate Limiters | named ⟨commit, limit⟩ pairs that several flows can share; none in the lab |
| List of Security Policies | names of security policies from MEF 88 that flows can be given |
| Business Importance Levels | an ordered list of labels and a default, for when there isn't enough bandwidth; `None` in the lab, so every flow counts the same (§9.12.2.8, `R66`) |
| List of Policies | named lists of policy criteria (below) |
| Flow Specification Groups, Flow Specifications | how packets are sorted into application flows (below) |

Two lines need comment.

**Each broadband and LTE line is its own UCS.** The lab draws one cloud, `inet`, and one, `lte`. MEF
counts every Internet access service separately, even from one provider, and its hybrid WAN example points
this out (Appendix B.1). It matters for breakout and backup, which are set per underlay attachment. The
intent marks `lte` as `type: public`; written as MEF attributes, each LTE line would be a Public UCS,
MEF's word for an Internet access service. The list holds
every underlay the service uses (§9.3), `hub2`'s lines included, though `hub2` has no UNI.

**Zones are MEF's segments.** A zone is a set of the subscriber's hosts named by address prefixes
(§7.12, §9.5). A packet's zone comes from its source address; a packet from an address in no zone is
discarded, unless one zone is marked Default. The lab's VRF `guest` becomes zone `guest`. MEF gets the
same isolation from a policy default: unless a policy says otherwise, a packet may only be delivered to a
host in its own zone (`ALLOWED-DESTINATION-ZONES` defaults to `[Self]`, §9.12.2.6). Guests reach guests;
nobody wrote a rule for it.

Why name groups of hosts at all, when a policy could match addresses directly? MEF 70.2 gives the reason as
commonality: a policy written once for a "Guest-Wifi" zone applies at every End Point where that zone
exists, instead of being repeated site by site (§7.12).

The trade-off is stated too. Zones cut the number of flow specifications but can raise the number of flows.
One specification, say email, matched in zones Human Resources and Finance at one UNI gives two flows, each
of which can get its own policy. A flow is defined by its UNI, its specification and its zone together, so
the same packets can be treated differently for different groups of hosts.

```show
title: Filling in lab-wan's service-wide lists
text: Step through the SWVC table as you would fill it from sdwan-network's intent file.
simplifies: The time intervals, reporting periods and security policies are left out; the lab sets none of them.
scene:
  type: table
  from: "sdwan-network, intent.yaml (transports, sites, segments) and lab.yaml (ipam)"
tables:
  "SWVC lab-wan":
    columns: [attribute, value, from the intent]
    rows: []
simulate:
  - caption: "One name, and one End Point per UNI. hub2 has no lan: line in the intent, so it adds none."
    tables:
      "SWVC lab-wan":
        set:
          - [Identifier, lab-wan, "-"]
          - [End Points, "7: hq-lan … br4-staff", "sites.*.lan, segments.guest"]
  - caption: "The underlays: the intent has three transports, but MEF counts every Internet line on its own. Six sites have broadband (br3's behind nat3), four have LTE."
    tables:
      "SWVC lab-wan":
        set:
          - [UCSs, "mpls, 6 inet-*, 4 lte-*", "transports, sites.*.wan"]
  - caption: "The zones: staff from every site's lan:, guest from the guest segment's lans:. No prefix is in both, as R20 requires."
    tables:
      "SWVC lab-wan":
        set:
          - [Zone staff, "10.0.0.0/24 … 10.4.0.0/24", "sites.*.lan"]
          - [Zone guest, "10.101.0.0/24, 10.102.0.0/24", "segments.guest.lans"]
    mark: {"SWVC lab-wan": {Zone staff: ok, Zone guest: ok}}
  - caption: "What the intent doesn't have stays empty: no extra Virtual Topologies (Swvc is built in), no business importance levels, no rate limiters."
    tables:
      "SWVC lab-wan":
        set:
          - [Virtual Topologies, "empty: Swvc only", "-"]
          - [Importance levels, None, "-"]
          - [Rate Limiters, empty, "-"]
    mark: {"SWVC lab-wan": {Virtual Topologies: muted, Importance levels: muted, Rate Limiters: muted}}
  - caption: "In the end the service-wide part of the contract fits in seven rows, every value traced to a line of the intent or left empty on purpose."
```

<details class="deeper"><summary>Going deeper: a Default zone, the reserved zone Internet, and zone-wide policies</summary>

**A Default zone.** A zone's prefixes may be the word `Default` instead of a list; then any host whose
address is in no other zone belongs to it, and no packet is dropped for having no zone (§9.5, `R21`,
`R23`). At most one zone may be Default (`R22`). It trades the default deny for convenience: a new subnet
added behind a router at `br2` would silently join it.

**The zone `Internet`.** It is reserved, and no subscriber zone may use it. Packets that arrive from the
Internet, not from a UNI, are put in it (`R25`), so egress policies can treat them on their own.

**Zone-wide policies.** Each zone in the list can carry pairs of ⟨flow specification, policy⟩ that apply at
every End Point where that zone is present, unless the End Point's own Policy Map overrides them. MEF's
own example sends web traffic from a Guest-Wifi zone straight to the Internet this way (§9.5). For the lab,
zone `guest` could carry ⟨`saas`, `guest-web`⟩, and both guest UNIs would get it without a line of their own.

</details>

```quiz
question: "Someone adds a subnet `10.2.50.0/24` behind a router on `br2`'s LAN side, but nobody updates the List of Zones. Under MEF 70.2, what happens to packets from those hosts?"
choices:
  - text: "They are discarded: their source address is in no zone"
    correct: true
    why: "A packet's zone comes from its source address, and a packet from a host in no zone is dropped (R23), unless one zone is Default. 10.2.50.0/24 is outside staff's 10.2.0.0/24."
  - text: "They join zone staff, because they enter at UNI br2-staff"
    why: "Zones are set by address prefixes, not by the UNI a packet comes through. The same UNI can carry hosts of several zones."
  - text: "They are forwarded with the policies of the ANY flow specification"
    why: "Flow specifications come after the zone: an application flow is a specification and a zone together. With no zone there is no flow to match."
```

## Sorting packets: application flows

An **Application Flow Specification** is a named set of match criteria; an **application flow** is the
packets at one UNI, in one direction, that match one specification and come from one zone (§8.1). The
name is loose on purpose: a flow can be "all Real-time Transport Protocol (RTP)", half of one video call, or every point-of-sale terminal
in a /24.

The criteria a provider must support are the IP 5-tuple and two more (Table 8):

| Criterion | Matches | Lab example |
|---|---|---|
| `SAV4`, `DAV4` (and v6) | source, destination prefixes | `198.51.100.12/30`, the SaaS app's addresses in the intent's `breakout:` |
| `PROTV4`, `NEXTHEADV6` | IP protocol | `udp` |
| `DSCP` | Differentiated Services Code Point | `46`, Expedited Forwarding (the lab doesn't mark it) |
| `SPORT`, `DPORT` | transport ports, as a list | the voice class's `4000` to `4999` |
| `APPID` | the provider's named matcher, possibly deep inspection | `RTP`, or a SaaS application by name |
| `ANY` | everything | the last entry, `else` |

The list is **ordered, and the first match wins** (§9.14). A packet that matches nothing is discarded
(`R96`), so a real list ends with `ANY`. All criteria in one entry must match together; "this OR that" is
two entries in one **group**, and the group gets one policy.

Both rules answer a real problem. Order matters because one specification's criteria can be a subset of
another's: "User Datagram Protocol (UDP) to ports 4000 to 4999" and "all UDP" both match a call, and only
the order says which one wins. MEF 70.2 therefore makes the order part of the agreed value, not a detail of
the provider's configuration (§9.14).

The AND-only entries are a limitation the standard admits. It says two things soften it: most criteria take
ranges or lists, and two specifications X AND Y and X AND W in one group behave almost like (X AND Y) OR (X
AND W). The lab's classes, checked in order with the first match winning, need the same habit: narrow
entries above broad ones.

The lab's `policies:` are exactly this: `voice` is `udp dport 4000-4999`, `backup` is `tcp dport 5201`,
checked in order, first match wins. `sdwan-ctl` turns them into an nftables connection mark per class.
The one difference is the end of the list: a flow no class matches takes BGP's routes over every
transport. MEF has no such fallback; the lab's behavior needs an explicit `ANY` entry with its own policy.

```show
title: br1-staff sorts three packets
text: Step through the lab's classes written as MEF flow specifications, and three packets from pc1 sorted by them.
simplifies: The direction is ingress at br1-staff only; the SaaS entry comes from the intent's breakout list, the rest from its policies.
scene:
  type: table
  from: "sdwan-network, intent.yaml policies and breakout (configs/ctl.sh)"
tables:
  "Flow specifications, in order":
    columns: [name, criteria]
    rows:
      - [voice, "PROTV4 udp, DPORT 4000-4999"]
      - [backup, "PROTV4 tcp, DPORT 5201"]
      - [saas, "DAV4 198.51.100.12/30"]
      - [else, ANY]
  "In at br1-staff, zone staff":
    columns: [packet from pc1, application flow]
    rows: []
simulate:
  - caption: "pc1's call: UDP from port 4000 to srv's port 4000. It matches voice, the first entry. Its source 10.1.0.10 is in zone staff, so its flow is ⟨voice, staff⟩ at br1-staff."
    tables: {"In at br1-staff, zone staff": {set: [["UDP 4000 to srv", "voice"]]}}
    mark: {"Flow specifications, in order": {voice: ok}}
  - caption: "pc1 opens the SaaS app at 198.51.100.14, TCP port 80. Not voice, not backup; it matches saas by destination."
    tables: {"In at br1-staff, zone staff": {set: [["TCP 80 to the SaaS app", "saas"]]}}
    mark: {"Flow specifications, in order": {voice: null, saas: ok}}
  - caption: "A ping to srv matches none of the first three. The lab would send it over BGP's routes; in MEF it reaches else, ANY, and gets else's policy."
    tables: {"In at br1-staff, zone staff": {set: [["ping to srv", "else (ANY)"]]}}
    mark: {"Flow specifications, in order": {saas: null, else: ok}}
  - caption: "In the end every packet in at br1-staff lands in exactly one flow. Without the ANY entry the ping would have matched nothing and been discarded (R96)."
    mark: {"Flow specifications, in order": {else: warn}}
```

```quiz
question: "You write the lab's two classes, `voice` and `backup`, as MEF flow specifications and nothing else. pc1 runs `ssh srv`. What happens to it?"
choices:
  - text: "It is discarded: it matches no specification, and R96 drops packets that fit no flow"
    correct: true
    why: "MEF 70.2 has no implicit best-effort class. To keep the lab's behavior (everything else over BGP's routes) the list needs a last ANY entry with a policy of its own."
  - text: "It gets the zone staff's default policy"
    why: "Zone-wide policies are given to flows, and a flow is a specification plus a zone. A packet that matches no specification is in no flow."
  - text: "It goes over the cheapest path, as in the lab"
    why: "That is sdwan-ctl's choice, not MEF's. In MEF terms the lab's fallback is an ANY entry whose policy allows every underlay."
```

## Policies and their criteria

A **policy** is a named list of policy criteria, assigned to application flows at an SWVC End Point (§8.4).
Ingress policies say how flows coming in at a UNI are forwarded; egress policies say only whether flows
heading out at a UNI are delivered or dropped. MEF 70.2 requires three criteria and recommends the rest
(Tables 5 and 6):

| Criterion | Values | If left out |
|---|---|---|
| `ENCRYPTION` (required) | always, on public underlays only, optional | not considered |
| `INTERNET-BREAKOUT` (required) | enabled, disabled | disabled |
| `PUBLIC-PRIVATE` (required) | private only, either | not considered |
| `BACKUP` | may use a backup underlay or not | may not |
| `VIRTUAL-TOPOLOGY` | a topology name | `Swvc`, the full mesh |
| `ALLOWED-DESTINATION-ZONES` | all, or a list (with `Self`) | `[Self]` |
| `BILLING-METHOD` | flat-rate only, usage-based only, either | not considered |
| `BUSINESS-IMPORTANCE` | a label from the SWVC's list | the default label |
| `PERFORMANCE` | metrics with limits (next section) | none |
| `BANDWIDTH` | a rate limiter ⟨commit, limit⟩ | none |
| `AF-SECURITY-INGRESS`, `-EGRESS` | a MEF 88 security policy | none |
| `EGRESS-BLOCK` | allow, discard | allow |

Most criteria are filters: each tunnel is eligible or not, and the eligible set is what's left (§9.12.1).
One rule holds the whole thing together: **if no path meets the policy, the packet is dropped** (§9.12.1,
requirement `R38`). A provider can't quietly send `Private-only` traffic over broadband because the private
line is down. If that is what you want during an outage, the policy must say `Either`, or allow a backup.

The standard spells out what the rule asks for: a packet is forwarded only if a path exists and that path
meets the flow's policy, and an underlay that fails either condition counts as not available. It also notes
that transient and failure situations can occur in which the conditions are not met (§9.12.1).

The standard doesn't give a reason for preferring a drop to a quiet detour, but the effect is plain: a
policy holds during an outage too. The price is that the subscriber has to think about outages when writing
policies, which is exactly what the voice example below does.

Written for the lab, three policies could read:

| Policy | Criteria |
|---|---|
| `voice` | `PUBLIC-PRIVATE Either`, `ENCRYPTION Required-Public-Only`, `BACKUP Enabled` |
| `saas` | `INTERNET-BREAKOUT Enabled`, `ALLOWED-DESTINATION-ZONES []` |
| `guest-web` | `INTERNET-BREAKOUT Enabled`, `ALLOWED-DESTINATION-ZONES []`, `BANDWIDTH guest-pool` |

The empty list in `saas` and `guest-web` is a MEF 70.2 detail: it sends that traffic only to the Internet,
never to another UNI (§9.12.2.6). The lab encrypts everything, which satisfies both encryption values.
`BACKUP Enabled` is in `voice` because the lab lets every flow use LTE as a last resort; leave it out and
the default, Disabled, drops the call instead (§9.12.2.7, `R64`, `R65`).

<details class="deeper"><summary>Going deeper: why the empty destination-zone list exists</summary>

In MEF 70.1 a flow with breakout enabled could only go to the Internet. MEF 70.2 lets it go to the
Internet or to another UNI, by destination address, and allows an empty list of destination zones so
that the old Internet-only behavior can still be written ([MEF 70.2 Appendix
D](https://www.mplify.net/wp-content/uploads/MEF-70.2.pdf)).

</details>

The backup default has a stated reason. A backup underlay may have less bandwidth or cost more, so the
standard lets each policy decide whether its flows may use one, and notes that flows allowed on backups will
likely be more resilient than those kept off them (§9.12.2.7). An LTE line billed per gigabyte would be one
such line: the call might be allowed there, the nightly file copy not.

What the table can't say is the lab's "voice **prefers** mpls". `PUBLIC-PRIVATE` only filters: Private-only
or Either, nothing in between. Among eligible paths the provider picks, unless the policy carries
`PERFORMANCE` (next section) or a criterion the provider defines itself. MEF allows that, but such a
criterion must be written down: its name, its values, what each does, and how it interacts with the others
(§9.12, `R36`, `R37`).

```show
title: The voice policy at br2, one underlay at a time
text: Step through which of br2's three underlays the voice policy leaves eligible as they fail one after the other.
simplifies: The policy is this lesson's example for the lab; the order of failures is invented to show each rule, and only br2's side of each path is filtered.
stage:
  nodes:
    br2: {at: [100, 250], label: br2}
    mpls: {at: [460, 70], kind: cloud, label: mpls (private)}
    inet: {at: [460, 250], kind: cloud, label: inet (public)}
    lte: {at: [460, 430], kind: cloud, label: lte (public)}
    hq: {at: [840, 250], label: hq}
  links:
    - br2-mpls
    - mpls-hq
    - br2-inet
    - inet-hq
    - br2-lte
    - lte-hq
start:
  ports:
    br2:mpls: {text: eligible, tone: ok}
    br2:inet: {text: eligible, tone: ok}
    br2:lte: {text: backup, tone: warn}
simulate:
  - caption: "PUBLIC-PRIVATE Either makes mpls and inet both eligible. lte-br2 is a backup attachment, and R63 keeps flows off it while a non-backup path exists. Which of the two the call uses is the provider's choice; the lab picks mpls."
    send:
      - {path: [br2, mpls, hq], label: voice, color: "#2b8a3e"}
  - caption: "The private line fails. inet is still eligible and not a backup, so the call moves there. Had the policy said Private-only, R38 would have dropped it."
    links: {br2:mpls: down}
    ports: {br2:mpls: {text: down, tone: muted}}
    send:
      - {path: [br2, inet, hq], label: voice, color: "#e8590c"}
  - caption: "Broadband fails too. Only lte is left. A policy without BACKUP counts as BACKUP Disabled (R65), and R64 says discard when only backup paths remain."
    links: {br2:inet: down}
    ports: {br2:inet: {text: down, tone: muted}}
    send:
      - {from: br2, to: lte, label: voice, color: "#c92a2a", drop: "BACKUP Disabled"}
  - caption: "With BACKUP Enabled, as in the table above, the call takes lte. In the end that matches the lab, where LTE routes wait at local preference 50 until nothing else is left."
    ports: {br2:lte: {text: in use, tone: ok}}
    send:
      - {path: [br2, lte, hq], label: voice, color: "#2b8a3e"}
```

### Who gets which policy

A policy reaches a flow in one of four ways: a zone-wide default for a specification or a group (in the
SWVC's list of zones), or an entry in one End Point's **Policy Map** for a specification or a group
(§10.4). The more local and the more specific wins: an End Point's entry beats a zone-wide one, a
specification beats its group (§10.4.1). A flow with no policy at all is dropped, and the reserved policy
`Block` drops one flow out of a group on purpose.

```quiz
question: "br2's private line and broadband are both down; its LTE line is up. The voice policy says `PUBLIC-PRIVATE Either` and has no `BACKUP` criterion. What must the provider do with pc2's call?"
choices:
  - text: "Drop it: BACKUP left out counts as Disabled, and only backup paths remain"
    correct: true
    why: "R65 makes a missing BACKUP criterion Disabled, and R64 discards such flows when only backup UCSs are left. The lab carries the call on LTE, so its policy needs BACKUP Enabled."
  - text: "Send it over LTE: Either allows any public underlay"
    why: "PUBLIC-PRIVATE is only one filter. Every criterion must be met, and BACKUP, even when left out, still rules out lte-br2."
  - text: "Send it through br1, which still has its lines"
    why: "Any path to hq must leave br2 over one of br2's own attachments, and the only one left is the backup."
```

## The PERFORMANCE criterion, step by step

`PERFORMANCE` is where SD-WAN's path choice lives. It names a **primary** metric with up to three limits and
any number of **secondary** metrics with one limit each (§9.12.2.9):

- **threshold**: worse than this, a path goes to the back of the list
- **ceiling**: at or worse than this, on the current path, the provider must move the flow if a better
  path is available
- **remediation**: at or past this, the provider should try to fix the current path instead (how is
  outside the standard; MEF mentions packets duplicated on purpose for loss remediation as one example, §13.2)

Between threshold and ceiling, the provider may keep the flow where it is. That gap is hysteresis written
into a contract: it stops flows flapping between two paths that are both nearly good. Appendix C of MEF
70.2 walks one example through four measurements, and the card below replays it on lab names.
`sdwan-network` itself measures nothing: its voice class is a fixed preference, and choosing by delay,
jitter and loss is the `sdwan-paths` module's subject.

The ceiling and remediation limits answer real problems, and MEF 70.2 describes the reasoning behind them (§9.12.2.9):

- **Too many moves.** Frequent path changes are undesirable because of the delay variation that can result,
  and moving several flows at once can make them ping-pong between paths. The ceiling exists to keep a flow
  where it is until its path is clearly bad.
- **A path worth repairing.** Remediation is another way to avoid moving a flow: techniques that improve its
  performance on the current path, usually at the cost of more resources. The standard leaves the techniques
  out of scope.
- **A trigger that would flap.** Remediation is triggered by the path's performance measured
  without remediation, so that it doesn't switch on and off around the trigger value.

<details class="deeper"><summary>Going deeper: ceiling and remediation are new in MEF 70.2</summary>

MEF 70.2 added both parameters to the PERFORMANCE criterion it inherited from MEF 70.1 ([MEF 70.2
Appendix D](https://www.mplify.net/wp-content/uploads/MEF-70.2.pdf)).

</details>

```show
title: MEF 70.2's PERFORMANCE example, replayed on three paths
text: Step through four measurements of one flow's three paths and see where the policy keeps or moves it.
simplifies: The numbers are MEF 70.2's own example (Appendix C, Tables 15 to 18), not measurements from the labs. Policy - primary one-way mean delay, threshold 10 ms, ceiling 12 ms, remediation 9 ms; secondary loss ratio, threshold 5 %.
stage:
  nodes:
    br1: {at: [120, 250], label: br1}
    mpls: {at: [500, 70], label: path A}
    hq: {at: [500, 250], label: path C}
    inet: {at: [500, 430], label: path B}
    br2: {at: [880, 250], label: br2}
  links:
    - {br1-mpls: A}
    - {mpls-br2: A}
    - {br1-hq: C}
    - {hq-br2: C}
    - {br1-inet: B}
    - {inet-br2: B}
simulate:
  - caption: "First measurement. A 8 ms and 4 % loss, B 11 ms and 1 %, C 10 ms and 3 %. B is over the delay threshold. A is the best of the rest, so the flow uses A."
    send:
      - {path: [br1, mpls, br2], label: "A: 8 ms, 4 %", color: "#2b8a3e"}
  - caption: "Second. A 9 ms, B 5 ms but 6 % loss, C 8 ms and 1 %. C is now a little better, but A is under the 12 ms ceiling, so the flow may stay. A has reached the 9 ms remediation value: the provider should start remediating A."
    send:
      - {path: [br1, mpls, br2], label: "A: 9 ms, remediate", color: "#e8590c"}
  - caption: "Third. A 11 ms is over the threshold but still under the ceiling, so the flow stays on A while remediation goes on. B fails both limits; C (9 ms, 5 %) is the only path inside both thresholds."
    send:
      - {path: [br1, mpls, br2], label: "A: 11 ms, stay", color: "#e8590c"}
  - caption: "Fourth. A 13 ms reaches the ceiling: the flow must move if a better path exists. B (5 ms) fails on loss, so it sorts behind C. The flow moves to C, and since C sits at 9 ms, remediation starts there."
    send:
      - {path: [br1, mpls, br2], label: "A: 13 ms", color: "#e8590c", drop: "ceiling reached"}
      - {path: [br1, hq, br2], label: "C: 9 ms, 4 %", color: "#2b8a3e"}
```

### What the metrics mean

MEF defines three metrics for `PERFORMANCE`, all one-way and all measured from UNI to UNI, so they include
the access links (§13):

| Metric | Definition (paraphrased) |
|---|---|
| One-Way Mean Packet Delay | the mean, over one evaluation interval, of the time from the first bit in at the ingress UNI to the last bit out at the egress UNI |
| One-Way Mean Packet Delay Variation | the mean absolute difference in delay between pairs of packets that entered a fixed time apart |
| One-Way Packet Loss Ratio | (sent − received) / sent, over the interval, duplicates counted once |

They count only **qualified packets**: unicast, not fragmented, not dropped by policy, not held on purpose
by a security function (§13.1). The standard defines what is measured, not how: it says plainly that it
doesn't specify how, or even whether, an implementation measures performance (§9.12.2.9). Probes are the
provider's choice, and the `sdwan-paths` module shows why a probe and an application can disagree.

```quiz
question: "A voice policy uses MEF's example limits: delay threshold 10 ms, ceiling 12 ms; loss threshold 5 %. The call is on path A, which now measures 12 ms and 1 %. Path B measures 8 ms and 2 %. What must the provider do?"
choices:
  - text: "Move the call to B: A has reached the ceiling and B meets both thresholds"
    correct: true
    why: "At or worse than the ceiling on the current path, the provider must move the flow if a better path is available. B is inside both thresholds, so it sorts ahead of A."
  - text: "Nothing: A is still under the loss threshold"
    why: "Delay is the primary metric here, and its ceiling is reached. Good loss on A doesn't cancel a ceiling on the primary metric."
  - text: "Only start remediating A, since remediation comes before moving"
    why: "Remediation is the provider's attempt to fix a path; it doesn't replace the duty to move the flow once the ceiling is reached and a better path exists."
```

## The UNI's own attributes

Each UNI has a list of its own (§11, Table 11):

| UNI attribute | Example for `br1-staff` |
|---|---|
| Identifier | `br1-staff` |
| L2 Interface | untagged on `eth1` (or a virtual LAN (VLAN)) |
| L2 Maximum Frame Size | at least 1522 bytes |
| IPv4 / IPv6 Connection Addressing | static: `br1` is `10.1.0.1` on `10.1.0.0/24` |
| Routing Protocols | none: the LAN's hosts use `br1` as their default gateway |
| Availability Objective | a percentage per reporting period, or none |
| Mean Time To Repair Objective | a number of minutes per reporting period, or none |

**Routing at the UNI** may be static, the Border Gateway Protocol (BGP) or Open Shortest Path First
(OSPF), and is needed only when there is a router on the subscriber's side. MEF fixes two distances:
the UNI's own subnets rank 0, routes toward other UNIs 200 (§11.6), so a site reachable at two UNIs
can be steered by distance. The next lesson uses that for a site with two edges. The BGP the lab's edges
run with each other is not this: it runs over the tunnels, inside the provider network.

The distances solve one specific problem: the same subscriber prefix reachable through two UNIs, and the
subscriber wanting to say which one the provider should use. MEF 70.2 is precise about how little they
do. They pick the egress UNI only; how packets get there is still the policy's business. They are only
relative to each other and may not match the administrative distances the provider's routers really use.
With two equal distances the provider may choose either UNI (§11.6).

**The two objectives** are where outages are counted. Availability is the share of the period the UNI was
working, after agreed exceptions such as maintenance (§11.7). Mean Time To Repair (MTTR) is the average
length of the outages that began in the period (§11.8). Both depend on what counts as an outage, which the
two sides must agree; MEF notes it is often based on trouble tickets rather than measured traffic. Two
overlapping tickets can be one outage or two, and the MTTR changes with that choice.

The objectives are attributes of each UNI, so they are counted site by site. The arithmetic has edge rules
you would otherwise argue about later. An outage that starts in one reporting period and ends in the next
counts for MTTR in the period where it started (§11.8). And because the outage and exception definitions
must be agreed for the service as a whole, they are the same at every UNI (§11.7).

<details class="deeper"><summary>Going deeper: the two UNI objectives are new in MEF 70.2</summary>

Availability and MTTR per UNI are new in MEF 70.2, which also removed an earlier service-wide uptime
attribute of the SWVC ([MEF 70.2 Appendix D](https://www.mplify.net/wp-content/uploads/MEF-70.2.pdf)).

</details>

```show
title: Four of the lab's UNIs, attribute by attribute
text: Step through the UNI attributes of four of sdwan-network's seven UNIs, filled in from the lab's address plan.
simplifies: Frame size and the IPv6 addressing are left out; the objectives are left empty because the lab agrees none.
scene:
  type: table
  from: "sdwan-network, lab.yaml ipam and the hosts' configs (pc1.sh, g1.sh)"
tables:
  "SD-WAN UNIs":
    columns: [UNI, L2 interface, IPv4 addressing, routing, objectives]
    rows:
      - [hq-lan, "?", "?", "?", "?"]
      - [br1-staff, "?", "?", "?", "?"]
      - [br1-guest, "?", "?", "?", "?"]
      - [br3-staff, "?", "?", "?", "?"]
simulate:
  - caption: "Each UNI is one untagged port on its edge, with the edge's address on the LAN: hq's eth1, br1's eth1 and eth4, br3's eth1."
    tables:
      "SD-WAN UNIs":
        set:
          - [hq-lan, "hq eth1, untagged", "10.0.0.1 on 10.0.0.0/24", "?", "?"]
          - [br1-staff, "br1 eth1, untagged", "10.1.0.1 on 10.1.0.0/24", "?", "?"]
          - [br1-guest, "br1 eth4, untagged", "10.101.0.1 on 10.101.0.0/24", "?", "?"]
          - [br3-staff, "br3 eth1, untagged", "10.3.0.1 on 10.3.0.0/24", "?", "?"]
  - caption: "No LAN has a router behind its UNI: pc1 points its default route at 10.1.0.1, g1 at 10.101.0.1. So every Routing Protocols list is empty (§11.6)."
    tables:
      "SD-WAN UNIs":
        set:
          - [hq-lan, "hq eth1, untagged", "10.0.0.1 on 10.0.0.0/24", "none", "?"]
          - [br1-staff, "br1 eth1, untagged", "10.1.0.1 on 10.1.0.0/24", "none", "?"]
          - [br1-guest, "br1 eth4, untagged", "10.101.0.1 on 10.101.0.0/24", "none", "?"]
          - [br3-staff, "br3 eth1, untagged", "10.3.0.1 on 10.3.0.0/24", "none", "?"]
    mark: {"SD-WAN UNIs": {hq-lan: {routing: ok}, br1-staff: {routing: ok}, br1-guest: {routing: ok}, br3-staff: {routing: ok}}}
  - caption: "The lab agrees no availability or repair objective. In the end each UNI is fully described by its port and its addressing; a real contract would add a percentage and minutes per reporting period."
    tables:
      "SD-WAN UNIs":
        set:
          - [hq-lan, "hq eth1, untagged", "10.0.0.1 on 10.0.0.0/24", "none", "none agreed"]
          - [br1-staff, "br1 eth1, untagged", "10.1.0.1 on 10.1.0.0/24", "none", "none agreed"]
          - [br1-guest, "br1 eth4, untagged", "10.101.0.1 on 10.101.0.0/24", "none", "none agreed"]
          - [br3-staff, "br3 eth1, untagged", "10.3.0.1 on 10.3.0.0/24", "none", "none agreed"]
    mark: {"SD-WAN UNIs": {hq-lan: {objectives: muted}, br1-staff: {objectives: muted}, br1-guest: {objectives: muted}, br3-staff: {objectives: muted}}}
```

```quiz
question: "The edges in `sdwan-network` all run BGP. What goes in `br1-staff`'s Routing Protocols attribute?"
choices:
  - text: "An empty list: pc1 uses br1 as its default gateway, and no router sits behind the UNI"
    correct: true
    why: "MEF 70.2 needs routing at the UNI only when the subscriber has a router there (§11.6). The provider still delivers 10.1.0.0/24 to the UNI because it is the UNI's own addressing."
  - text: "BGP, AS 65101, because br1 speaks BGP"
    why: "br1's BGP runs over the tunnels to other edges, inside the provider network. Nothing on the LAN side speaks BGP to br1."
  - text: "Static, with a route to every other branch"
    why: "Routes toward other UNIs are the provider's job; the subscriber only needs a default route to br1, which is host configuration, not a UNI attribute."
```

## The underlay's attributes

Each UCS, and each attachment to it, carries only what policies need (§12):

| Attribute | Values | Lab example |
|---|---|---|
| UCS Type | Public (Internet access) or Private | `mpls` Private; each `inet-*` and `lte-*` Public (the intent's `type:`) |
| UCS Billing Method | flat-rate or usage-based | the lab sets none; an LTE line billed per gigabyte would be usage-based |
| UCS End Point Backup | yes or no, per attachment | Enabled on `lte-hq`, `lte-hub2`, `lte-br2`, `lte-br4` (the intent's `backup: true`) |
| UCS End Point Breakout | allowed or not, per attachment | allowed on `inet-hq`, `inet-br1`, `inet-br2` and `inet-br4` for the SaaS app (the intent's `breakout.sites`); not on `inet-br3` or `inet-hub2` |

A **backup** underlay carries flows only when no non-backup path is available, and only flows whose policy
allows it (§9.12.2.7). If breakout is not allowed at an attachment, Internet-bound flows cross the overlay
to an edge where it is (§12.3.3). Allow breakout only on `inet-hq`, and that is how "everything to the
Internet leaves through head office" is written in MEF terms.

With breakout, an SD-WAN Edge that has an Internet access underlay can forward a flow's packets straight to
the Internet instead of over a tunnel to another edge. The same section of the standard lists the three
cases in which Internet-bound packets cross the overlay to another edge instead of leaving locally (§7.14):

- the ingress edge has no Internet access underlay
- it has one that is down
- it has one where breakout isn't enabled

The first two are facts about the network. Only the third is a choice the two sides write down, as the UCS
End Point Breakout attribute.

The intent says `backup: true` once, for the whole transport; MEF sets it per attachment (§12.3.2). The two
agree in the lab because every LTE line is a backup. A contract could make LTE a backup at `br2` and the
only line at some new site; the intent, as written, can't.

Internet-bound packets that leave at the local edge skip most policy criteria: only `BANDWIDTH`,
`BILLING-METHOD` and the security criterion still apply (§9.12.2.5, `R54`). Encryption and the private-only
rule mean nothing for a packet that has already left the overlay. If the subscriber wants NAT there, the
SWVC End Point's NAT attribute names the public prefix (§10.5). For `br2-staff` in the lab that is
`203.0.113.6/32`, the address the SaaS app saw in the lab's capture.

```show
title: Where br2's SaaS traffic may leave
text: Step through one SaaS connection from pc2 and the two attributes on each of br2's attachments that decide where it leaves.
simplifies: "The private WAN is left out. The third step is a what-if; in the lab breakout is allowed at br2."
stage:
  nodes:
    pc2: {at: [60, 220], kind: host, label: pc2}
    br2: {at: [260, 220], label: br2}
    inet: {at: [520, 220], kind: cloud, label: inet}
    saas: {at: [840, 80], kind: server, label: SaaS app}
    hq: {at: [840, 360], label: hq}
    lte: {at: [520, 420], kind: cloud, label: lte}
  links:
    - pc2-br2
    - br2-inet
    - inet-saas
    - inet-hq
    - br2-lte
    - lte-hq
start:
  ports:
    br2:inet: {text: breakout on, tone: ok}
    br2:lte: {text: backup, tone: warn}
    hq:inet: {text: breakout on, tone: ok}
simulate:
  - caption: "Two attributes per attachment. inet-br2 is Public, not a backup, breakout allowed. lte-br2 is Public and a backup, with no breakout: the intent lists only inet for it."
  - caption: "pc2 opens the SaaS app at 198.51.100.14. Its flow's policy has INTERNET-BREAKOUT Enabled and inet-br2 allows breakout, so it leaves straight out. With NAT 203.0.113.6/32 at br2-staff the app sees br2's public address, as in the lab's capture."
    send:
      - {path: [pc2, br2, inet, saas], label: "→ 198.51.100.14", color: "#2b8a3e"}
  - caption: "What if breakout were not allowed at inet-br2? R178 forbids sending the flow out there to anything but another edge. The provider carries it over a tunnel to hq, where breakout is allowed."
    ports: {br2:inet: {text: breakout off, tone: bad}}
    send:
      - {path: [pc2, br2, inet, hq], label: tunnel to hq, color: "#e8590c"}
      - {path: [hq, inet, saas], label: out at hq, color: "#e8590c"}
  - caption: "In the end the same flow reaches the app either way: the attachment's Breakout attribute decides only where it leaves the overlay."
```

```quiz
question: "pc2's SaaS flow has `INTERNET-BREAKOUT Enabled`, but the contract sets UCS End Point Breakout Disabled on `inet-br2`. What does MEF 70.2 require?"
choices:
  - text: "Carry the flow over the overlay to an edge whose attachment allows breakout, such as hq, and send it out there"
    correct: true
    why: "R178 forbids breakout at that attachment, and §12.3.3 says the flow can be forwarded over TVCs to another edge that allows it. The policy's other criteria apply until it gets there."
  - text: "Drop the flow"
    why: "Dropping is for a flow whose policy says INTERNET-BREAKOUT Disabled (R53). Here the policy allows breakout; only the place is restricted."
  - text: "Send it out of inet-br2 anyway, since the policy allows breakout"
    why: "The policy says the flow may go to the Internet; the attachment's attribute says where it may not leave. Both must hold."
```

## Why both sides need the same words

Without shared words, an offer says "application-aware routing with sub-second failover" and a contract
says "99.9 % availability", and nobody can tell whether they describe the same thing. With them, both sides
fill in the same table. The subscriber can ask two providers for the same SWVC and compare the answers
line by line. The provider can say which criteria it supports and which it doesn't. And when something
breaks, "the voice policy was `Private-only`, the private line was down, so `R38` dropped the calls" is
a sentence both sides read the same way.

The lab's intent file is the same idea, smaller. `sdwan-ctl` turns about fifty lines of YAML into every
edge's configuration; MEF 70.2 turns a filled-in list into the provider's obligations. Reading one through
the other shows where each line lands.

```show
title: br2's policy, read in MEF 70.2's words
text: Step through the five policy lines sdwan-ctl printed for br2 and the attributes each one becomes.
simplifies: The tunnel table that comes first in the output is left out; the attribute names on the right are this lesson's mapping.
scene: {type: terminal, host: "ctl", prompt: "$", from: "sdwan-network, sdwan-ctl render br2, run on Dec 24"}
simulate:
  - caption: "The controller's summary of what br2 gets beyond its tunnels: five lines, all from the intent."
    run:
      cmd: sdwan-ctl render br2 | sed -n '9,13p'
      out: |
          segment guest: VRF table 101, LAN port eth4
          class voice (mark 1): udp dport 4000-4999 -> prefers mpls (table 201)
          class backup (mark 2): tcp dport 5201 -> prefers inet (table 202)
          breakout: 198.51.100.12/30 straight out of inet, with source NAT
          firewall: on the underlay ports, only this edge's tunnels, pings and replies come in
  - caption: "The guest segment is a zone, guest, and a second UNI and End Point at br2, br2-guest on eth4."
    run:
      hl: {"segment guest: VRF table 101, LAN port eth4": info}
  - caption: "Each class is a flow specification (PROTV4 udp, DPORT 4000 to 4999) and a policy. The word prefers has no Table 5 or 6 criterion: it would be a provider-defined one, written down (R36)."
    run:
      hl: {"prefers mpls": warn}
  - caption: "Breakout is three things: a flow specification on DAV4 198.51.100.12/30 with INTERNET-BREAKOUT Enabled, Breakout allowed on inet-br2, and the NAT attribute at br2-staff."
    run:
      hl: {"breakout: 198.51.100.12/30 straight out of inet, with source NAT": ok}
  - caption: "The firewall goes further than MEF's R56, which only keeps Internet traffic out of UNIs where nothing breaks out. In the end four lines map onto attributes and the firewall is a security function, which MEF names from MEF 88."
    run:
      hl: {"firewall: on the underlay ports, only this edge's tunnels, pings and replies come in": muted}
```

```quiz
question: "A provider's offer says: \"Voice prefers the private line and fails over to broadband.\" You want that in MEF 70.2 terms. Which part has no criterion in Tables 5 and 6?"
choices:
  - text: "\"Prefers the private line\": PUBLIC-PRIVATE only filters (Private-only or Either), so a preference needs PERFORMANCE or a provider-defined criterion"
    correct: true
    why: "Among eligible paths the provider chooses. A stated preference has to be a criterion of its own, with its values and behavior written down (R36), or expressed as performance limits."
  - text: "\"Fails over to broadband\": failover isn't in MEF 70.2"
    why: "It is: PUBLIC-PRIVATE Either keeps broadband eligible, so when the private line goes, the flow may move there. Private-only would drop it (R38)."
  - text: "Neither: PUBLIC-PRIVATE Private-only says both"
    why: "Private-only rules broadband out entirely; with the private line down, R38 drops the calls instead of failing over."
```

## What MEF 70.2 leaves out

The standard is careful about its edges. Some things are out of scope; others are given to other
documents or to the provider:

- **Multicast and broadcast.** It forwards them but sets requirements for unicast only (§7.16.1).
- **How tunnels are built.** TVCs have no attributes; encryption strength and type are out of scope, as
  are ways of joining edges that sit on different underlays (§7.10, §9.12.2.1).
- **How performance is measured, and how remediation works** (§9.12.2.9).
- **Security functions themselves.** They come from MEF 88 by name; Mplify 117.1, for Secure Access Service Edge (SASE), moved its
  security functions to MEF 138.
- **More than one SWVC on one edge** (§7.9), which is how many products carry fully separate customer
  networks.
- **Price and commercial terms** (§7.1), and how the two sides agree on values.

A **Virtual Topology** looks like a tunnel layout but isn't one. It says which End Points an application
flow may leave at (§7.13, §9.6): `multipoint-to-multipoint` lets every member reach every other;
`rooted-multipoint` lets a leaf reach only the roots (`R50`). The lab's guest segment is `topology:
hub-spoke`, yet `g1` reaches `g2` through `hq`. Written in MEF terms, guests are in the built-in `Swvc`;
hub-and-spoke is how the provider built the tunnels, and that has no attribute.

None of these are gaps in an offer you can ignore. They are the places where the offer has to speak for
itself, and `sdwan-reading-buying` turns them into questions.

```show
title: What the lab builds that MEF 70.2 doesn't describe
text: Step through the things MEF 70.2 leaves to the provider or to other documents, and what sdwan-network does for each.
simplifies: The lab column is from sdwan-network's workbook and intent; price and multicast are left out, since the lab has neither.
scene:
  type: table
  from: "sdwan-network workbook (run on Dec 24) and intent.yaml"
tables:
  "Left out of MEF 70.2":
    columns: [topic, MEF 70.2, sdwan-network]
    rows:
      - [tunnels, "?", "?"]
      - [measurement, "?", "?"]
      - [security functions, "?", "?"]
      - [SWVCs per edge, "?", "?"]
simulate:
  - caption: "Tunnels have no attributes. The lab has seventeen WireGuard tunnels, laid out regionally, and the guest segment's hub-and-spoke through hq: all the provider's choice."
    tables: {"Left out of MEF 70.2": {set: [[tunnels, "TVCs: no attributes", "17 WireGuard, regional"]]}}
    mark: {"Left out of MEF 70.2": {tunnels: info}}
  - caption: "How a path is measured is the provider's business. The lab measures nothing: voice has a fixed preference for mpls."
    tables: {"Left out of MEF 70.2": {set: [[measurement, "the provider's choice", "none: a fixed preference"]]}}
    mark: {"Left out of MEF 70.2": {measurement: info}}
  - caption: "Security functions are named from MEF 88. The lab's is the firewall sdwan-ctl puts on every edge's underlay ports."
    tables: {"Left out of MEF 70.2": {set: [[security functions, "by name, from MEF 88", "sdwan_fw on every edge"]]}}
    mark: {"Left out of MEF 70.2": {security functions: info}}
  - caption: "In the end the lab fits in one SWVC: its guest VRF is a zone, not a second service. Everything in the right-hand column is what an offer has to describe in its own words."
    tables: {"Left out of MEF 70.2": {set: [[SWVCs per edge, "one (§7.9)", "one: the guest VRF is a zone"]]}}
    mark: {"Left out of MEF 70.2": {SWVCs per edge: ok}}
```

```quiz
question: "The lab's guest segment is `topology: hub-spoke` through hq, and g1 at br1 reaches g2 at br2. Which MEF 70.2 Virtual Topology describes the guests' service?"
choices:
  - text: "The built-in Swvc: every guest End Point may reach every other; hub-and-spoke is only how the tunnels are built"
    correct: true
    why: "A Virtual Topology limits where a flow may leave, not which tunnels carry it. Guests reach guests at both branches, which is multipoint-to-multipoint, and tunnels have no attributes."
  - text: "A rooted-multipoint topology with hq as the root"
    why: "Then br1-guest and br2-guest would be leaves and could reach only the root (R50): g1 could not reach g2. hq has no guest UNI either."
  - text: "None: the guest segment is a second SWVC"
    why: "MEF 70.2 describes one SWVC per edge (§7.9). The guest VRF maps to zone guest inside lab-wan, with its own UNIs."
```

## Security lens

- **The UNI is a trust boundary.** Everything behind it is the provider's: edges, keys, controllers. The
  attributes let you state encryption needs (`ENCRYPTION`) but not key handling or who can log in to an
  edge. Ask for those separately.
- **Defaults are security settings.** Breakout disabled, `[Self]` for destination zones and backup off are
  safe defaults (§9.12.2). A policy that sets `ALLOWED-DESTINATION-ZONES All` for convenience removes the
  segment boundary for every flow it covers.
- **Unmatched means dropped.** Packets in no zone or no flow are discarded (§9.5, §9.14). That is a
  default deny; keep the `ANY` entry's policy as narrow as the business allows.
- **Internet traffic in is blocked at a UNI unless some flow there may break out** (§9.12.2.5, `R56`). Turning
  on breakout for one flow opens the return path for Internet traffic at that UNI, subject to egress
  policies.

## Summary

- A service attribute is one piece of information the subscriber and the provider agree on. It describes
  behavior the subscriber can see and doesn't constrain how the provider builds the service.
- The SD-WAN UNI is where the provider's responsibility starts, and every performance figure runs from UNI
  to UNI.
- The SWVC, its End Points, the UNIs and the underlay services carry attributes. Edges and TVCs carry none,
  so a policy can't name a tunnel.
- An application flow is the packets at one UNI, in one direction, that match one flow specification and
  come from one zone. Specifications are tried in order, and a packet in no
  zone or no flow is discarded (unless one zone is marked Default).
- Most policy criteria are filters. If no path meets a flow's policy, the packet is dropped, so a policy has
  to be written with outages in mind.
- Defaults are restrictive: breakout is disabled, backup underlays may not be used, and a packet may be
  delivered only inside its own zone.
- In PERFORMANCE, a path past the threshold sorts last, a current path at the ceiling must be left if a
  better one is available, and remediation tries to repair the current path.
- MEF 70.2 leaves tunnel construction, encryption strength, the measurement method, security functions and
  price to the provider or to other documents.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Service attribute | One item of information that subscriber and provider agree on, describing how the service behaves | What a service attribute is |
| SD-WAN User Network Interface (UNI) | The demarcation point between the subscriber's responsibility and the provider's | Where the provider's job starts: the UNI |
| SD-WAN Virtual Connection (SWVC) | The one virtual connection that is the service as the subscriber sees it | Four objects carry attributes, two don't |
| SWVC End Point | The SWVC's object at one UNI: its underlay attachments, policies and NAT | Four objects carry attributes, two don't |
| Underlay Connectivity Service (UCS) End Point | One edge's attachment to one underlay service | Four objects carry attributes, two don't |
| Zone | A set of the subscriber's hosts, named by address prefixes | The service-wide lists (the SWVC) |
| Application flow | The packets at one UNI, in one direction, that match one specification and come from one zone | Sorting packets: application flows |
| Policy | A named list of policy criteria, assigned to application flows at an End Point | Policies and their criteria |
| Threshold | The limit past which a path goes to the back of the list | The PERFORMANCE criterion, step by step |
| Ceiling | The limit at which the provider must move the flow if a better path is available | The PERFORMANCE criterion, step by step |
| Remediation | Improving a flow's performance on its current path instead of moving it | The PERFORMANCE criterion, step by step |
| Internet breakout | Forwarding a flow from the edge straight to the Internet instead of over a tunnel | The underlay's attributes |

## Check your understanding

1. The private line at branch 1 fails. Voice's policy says `PUBLIC-PRIVATE Private-only`. What happens to
   calls, and what must change if they should keep working?

   <details class="deeper"><summary>Answer</summary>

   No path meets the policy, so the provider must drop the packets (`R38`). To keep calls up, the policy must
   allow `Either` (with `ENCRYPTION Required-Public-Only` to protect them on broadband), or the
   subscriber must accept the outage.

   </details>

2. A guest's laptop at `br1` sends a packet to `srv` at head office. Nobody wrote a rule about guests and
   staff. Which MEF 70.2 default stops it?

   <details class="deeper"><summary>Answer</summary>

   `ALLOWED-DESTINATION-ZONES` defaults to `[Self]`: a packet may be delivered only to a host in its own
   zone. The guest is in zone `guest`, `srv` in `staff`, so the packet is not delivered.

   </details>

3. A flow's current path measures 11 ms one-way mean delay. Its policy has threshold 10 ms, ceiling 12 ms.
   Must the provider move it?

   <details class="deeper"><summary>Answer</summary>

   No. The path is over the threshold, so it sorts behind paths that meet it, but the provider is obliged to
   move the flow only at or above the ceiling. Below it the provider may move or stay.

   </details>

4. Why can't a subscriber write a policy that says "use the tunnel between `br1` and `hq` over the private
   WAN"?

   <details class="deeper"><summary>Answer</summary>

   TVCs have no service attributes, so policies can't refer to them. The subscriber states what the flow
   needs (private only, encrypted, a delay limit), and the provider chooses tunnels that meet it.

   </details>

## Where you'll see this

- `sdwan-network`: the network this lesson maps, built from one intent file; LTE as a backup, breakout at four sites, the guest segment.
- `wan-reading-overlay-scale`: the part names (Edge, UCS, TVC, Path, Virtual Topology) this lesson builds on.
- `wan-overlay-mesh-segments`: two UNIs on one edge and a guest zone, built with a VRF.
- `wan-sd-wan-by-hand`: application flow specifications written as `ip rule`, and a delay threshold in a
  probe script.
- `sdwan-reading-design`: UNI routing distances used for a site with two edges.
- `sdwan-reading-buying`: the parts MEF 70.2 leaves out, turned into questions for an offer.

## Reference

- MEF 70.2, [*SD-WAN Service Attributes and Service Framework*](https://www.mplify.net/resources/mef-70-2-sd-wan-service-attributes-and-service-framework/) (October 2023; [PDF](https://www.mplify.net/wp-content/uploads/MEF-70.2.pdf)): §6–§7 (service, UNI, SWVC, UCS, Edge, TVC, Zone, Virtual Topology, Internet Breakout, rate limiters), §8 (application flows and policies), §9 Table 4, §9.3, §9.5, §9.6 and §9.12 (SWVC attributes, zones, virtual topologies, policy criteria, `R36`, `R38`, BACKUP, PERFORMANCE), §10.3–§10.5 (UCS End Point lists and `R102`, policy map, precedence, NAT), §11 (UNI attributes, routing distances, availability, MTTR), §12 (UCS attributes, `R178`), §13 (performance metrics), Appendix B (use cases), Appendix C (the PERFORMANCE example replayed above); also §2 (supersedes MEF 70.1), §7.1 (attributes don't constrain implementations), §7.16 (derived from MEF 61.1), §3 (terms adapted from MEF 10.4 and MEF 61.1), §6 and §6.2 (an SD-WAN service as a Virtual Private Routed Network over several underlays), §7.4 (why the UNI's location matters, R1, R2), §7.8 (several UNIs per edge), §7.10 (what a TVC is and why there can be several), §7.12 (why zones), §7.14 (Internet Breakout, when it happens at another edge), §9.12.1 (the two conditions of R38), §9.12.2.7 (why BACKUP exists), §9.12.2.9 (why ceiling and remediation), §9.14 (why order matters, AND-only entries and groups), Appendix D (changes from MEF 70.1), Appendix E (contributors). This lesson paraphrases it; MEF asks that any reproduction carry "Reproduced with permission of MEF Forum."
- MEF, [*MEF Publishes Industry's First SD-WAN Standard*](https://www.mplify.net/news/mef-publishes-industrys-first-sd-wan-standard/) (press release, Los Angeles, 21 August 2019): MEF 70's publication, its framing as shared terminology, the contributing member companies
- Mplify, [*Mplify Emerges as New Brand for MEF*](https://www.mplify.net/news/mplify-emerges-as-new-brand-for-mef-reflects-bold-vision-for-the-ai-driven-digital-economy) (press release, Los Angeles, 24 June 2025): the rename, and MEF's role in standardizing Carrier Ethernet
- [RFC 10090](https://datatracker.ietf.org/doc/rfc10090/): *BGP Usage for Software-Defined WAN (SD-WAN) Overlay Networks* (November 2026), the account of BGP in SD-WAN overlays the design lesson uses
- Mplify 119, [*Universal SD-WAN Edge Implementation Agreement*](https://www.mplify.net/resources/mplify-119-universal-sd-wan-edge-implementation-agreement/) (June 2025): §6 Introduction (many service providers run several SD-WAN vendors' products, each with its own mechanisms between edges and manager) (Introduction)
- MEF 88, *Application Flow Security for SD-WAN Services* (November 2021), named by MEF 70.2 for security policies
- Mplify 117.1, [*SASE Service Attributes and Service Framework Revision*](https://www.mplify.net/resources/mplify-117-1-sase-service-attributes-and-service-framework-revision/) (June 2025), Appendix C: security functions now from MEF 138
- [RFC 2764](https://www.rfc-editor.org/rfc/rfc2764.html): *A Framework for IP Based Virtual Private Networks* (Gleeson, Lin, Heinanen, Armitage, Malis; February 2000), the Virtual Private Routed Network model MEF 70.2 builds its forwarding on; §5.1 (the definition)
- The lab values (sites, LANs, transports, classes, breakout, the `sdwan-ctl render br2` output and br2's public address) are from `sdwan-network`: its `configs/ctl.sh` (the intent), `lab.yaml` and its workbook's run on Dec 24; the attribute values in the tables are this lesson's worked example, not a real service
