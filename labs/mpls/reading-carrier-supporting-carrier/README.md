# Carrier supporting carrier: a VPN for another provider

## Introduction

**The problem.** A national provider runs a large Multiprotocol Label Switching (MPLS) backbone. It sells Layer 3 Virtual Private Networks (L3VPNs) to companies. One of its customers is not a company but a smaller provider: a regional carrier with sites in three cities and no fiber between them. The regional carrier wants to run its own MPLS network, with its own VPN customers, as if its own links joined those cities.

The national provider's answer is **carrier supporting carrier (CSC)**, also called carrier's carrier. It is an L3VPN whose customer is itself a carrier. Request for Comments (RFC) 4364 §9 defines it, in the same standard as the L3VPN you know.

The names are a mouthful. The backbone's router facing the customer carrier is the Carrier Supporting Carrier Provider Edge (CSC-PE). The customer carrier's router facing it is the Carrier Supporting Carrier Customer Edge (CSC-CE). Here they all are once:

| Name | Who | Here |
|---|---|---|
| backbone carrier | sells the VPN | the national provider |
| customer carrier | buys it, and runs its own MPLS on top | the regional carrier |
| CSC-PE | the backbone's Provider Edge (PE) router facing the customer carrier | `bb-pe1`, `bb-pe2` |
| CSC-CE | the customer carrier's Customer Edge (CE) router facing the backbone | `cc-ce1`, `cc-ce2` |
| customer carrier PE | the customer carrier's own PE, where its customers attach | `cc-pe1`, `cc-pe2` |

**Where it came from.** The L3VPN design this builds on is the story of `mpls-reading-l3vpn-architecture`. The question of a carrier as customer is as old as that design. In March 1999 Eric Rosen and Yakov Rekhter of Cisco, in RFC 2547, the first RFC to describe the design, already considered a customer that is an Internet provider. They sketched one way to connect it, in which the customer's sites form a Border Gateway Protocol (BGP) confederation with two BGP connections from each site to the backbone. Then they pointed to "a much simpler technique": if the customer's edge routers support MPLS, the provider can be treated as a stub VPN ([RFC 2547 §6](https://www.rfc-editor.org/rfc/rfc2547.html#section-6), described in §8.2). In 1999 that took one short subsection. The 2006 standard gives the case a section of its own.

**Where this lesson fits.** This reading follows the `mpls-inter-as` series of the MPLS module, whose last lab, `mpls-inter-as-option-c`, is the closest to CSC: labeled loopbacks between two networks. CSC itself is a reading, not a lab, because the routers the labs run can't yet hand labels to a customer carrier inside a customer's routing table; the section on what FRR can and can't do explains why. The module goes on with fast reroute in `mpls-isis-rlfa-lfa-gap`.

## Before you start

This lesson assumes you know the ordinary L3VPN well. It builds on:

- **MPLS basics:** pushing, swapping and popping labels, LDP, and penultimate hop popping, where the
  router before the last one removes the top label.
- **MPLS L3VPN architecture:** VRFs, Route Distinguishers, Route Targets, VPNv4 routes, and the stack of
  a transport label over a VPN label.
- **BGP:** internal and external sessions, autonomous systems, and next hops.

The comparison near the end also mentions the three inter-AS options. The table there describes each
one, so you don't need the inter-AS labs first.

## The idea: carry the carrier's loopbacks, not its customers

An ordinary L3VPN puts every route the customer has into a Virtual Routing and Forwarding (VRF) instance on the backbone, a separate routing table per customer. The backbone carries those routes between its PEs as VPNv4 routes: IPv4 prefixes with a Route Distinguisher in front, so that two customers' overlapping addresses stay apart (RFC 4364 §4.1). For a carrier, "every route" could be the whole Internet routing table, or the routes of hundreds of VPN customers. The backbone has no wish to hold those.

The standard has a name for the customer that causes this. A **transit VPN** passes on routes it received from third parties. A **stub VPN** has only routes of its own, and nearly every company network is a stub ([RFC 4364 §7](https://www.rfc-editor.org/rfc/rfc4364.html#section-7)). A carrier is a transit network by nature. CSC is the trick that makes it look like a stub to the backbone.

CSC carries far less. The backbone's VRF holds only the customer carrier's **internal** routes: its routers' loopbacks and links. The customer carrier's own customer routes stay in its own Border Gateway Protocol (BGP) sessions between its own PEs. These are internal BGP (iBGP) sessions, inside one carrier's network, and they run over the backbone as if over a long cable.

For that to work, the customer carrier's Internet Protocol (IP) packets must cross the backbone **with labels**. That way the customer carrier's PEs can keep their own VPN labels on the packets end to end. This is the one thing that makes CSC different from a normal L3VPN: the link between CSC-CE and CSC-PE is labeled.

RFC 4364 §9 puts it as a short list of duties:

- The CE routers should send the PE "ONLY those routes that are internal to the VPN" (capitals in the original). The backbone can then treat the VPN as a stub.
- The CEs must be able to receive labels from the PE and send it labeled packets.
- The PE gives the CE a label for every route it sends.
- The carrier's sites run BGP among themselves for everything else, the "external" routes.

None of this is a new protocol. It is the ordinary L3VPN machinery with one more labeled hop at each end.

Both sides gain, and both pay something:

| | Gains | Pays |
|---|---|---|
| backbone carrier | a few dozen routes to carry, however large the customer grows | must exchange labels with, and check labels from, a router it doesn't manage |
| customer carrier | its own customers and routes stay its own business | its edge routers must run MPLS, and its label paths now depend on another company |

The table is the lesson's own summary, not text from the RFC. The last cell is the one to remember when something breaks. The customer carrier's sessions and VPN routes can only work if the labeled path to the far loopback is whole. Part of that path lies in a network it can't look into. Its first check is therefore a simple one: does the far PE's loopback have a label here?

```mermaid
flowchart LR
  subgraph cc1["customer carrier, city A"]
    ccpe1["cc-pe1"] --- ccce1["cc-ce1 (CSC-CE)"]
  end
  subgraph bb["backbone carrier"]
    bbpe1["bb-pe1 (CSC-PE)"] --- p["p"] --- bbpe2["bb-pe2 (CSC-PE)"]
  end
  subgraph cc2["customer carrier, city B"]
    ccce2["cc-ce2 (CSC-CE)"] --- ccpe2["cc-pe2"]
  end
  ccce1 -- "labeled link in VRF" --- bbpe1
  bbpe2 -- "labeled link in VRF" --- ccce2
  ccpe1 -. "iBGP VPNv4, over the backbone" .- ccpe2
```

```show
title: "What sits in the backbone's VRF: a normal customer and a carrier"
text: Compare the routes the CSC-PE must hold for a normal customer and for a customer carrier.
simplifies: One CSC-PE and one CE; route counts are an example.
stage:
  nodes:
    cust: {at: [60, 60], kind: router, label: "enterprise CE"}
    ccce: {at: [60, 220], kind: router, label: "cc-ce1 (CSC-CE)"}
    pe: {at: [330, 140], kind: router, label: "bb-pe1"}
    core: {at: [560, 140], kind: router, label: "backbone"}
  links: [cust-pe, ccce-pe, pe-core]
tables:
  "bb-pe1: routes per VRF":
    columns: [VRF, routes, what they are]
    rows:
      - [enterprise, "—", "—"]
      - [regional carrier, "—", "—"]
simulate:
  - caption: The enterprise CE advertises its 40 office subnets. They all go into its VRF on bb-pe1 and across the backbone as VPNv4 routes.
    send:
      - {from: cust, to: pe, label: "40 routes", color: "#1c7ed6"}
    tables: {"bb-pe1: routes per VRF": {set: [[enterprise, "40", "the customer's own subnets"]]}}
  - caption: The regional carrier has thousands of customer routes, but its CSC-CE advertises only its own loopbacks and links, a few dozen routes.
    send:
      - {from: ccce, to: pe, label: "loopbacks + labels", color: "#1c7ed6"}
    tables: {"bb-pe1: routes per VRF": {set: [[regional carrier, "30", "the carrier's loopbacks and links"]]}}
  - caption: The carrier's thousands of customer routes never touch the backbone's tables. Its own PEs exchange them over iBGP, end to end, inside labeled packets the backbone just switches.
    send:
      - {path: [ccce, pe, core], label: "labeled packets", color: "#e8590c"}
```

```quiz
question: "Why does a backbone carrier prefer CSC over carrying a customer carrier's routes in an ordinary L3VPN?"
choices:
  - text: "Because CSC encrypts the customer carrier's traffic"
    why: "Neither L3VPN nor CSC encrypts anything; both separate traffic with VRFs and labels."
  - text: "Because the backbone's VRF then holds only the customer carrier's internal routes, not all of its customers' routes"
    correct: true
    why: "The customer carrier's customer routes stay in its own iBGP between its own PEs. The backbone holds a few dozen loopbacks instead of thousands of routes."
  - text: "Because a VRF can only hold IPv4 routes from one AS"
    why: "A VRF holds whatever routes are imported into it, from any AS; the problem with the ordinary way is only the number."
```

## How labels cross between CSC-CE and CSC-PE

For each loopback the customer carrier advertises, the CSC-PE must hand back a label, and the CSC-CE must use it. RFC 4364 §9 only says labels must be distributed, not with which protocol, and it gives no preference. Two protocols can do it:

- **BGP labeled unicast** (BGP-LU, RFC 8277) between CSC-CE and CSC-PE, **inside the VRF**. The CSC-CE advertises its carrier's loopbacks with labels; the CSC-PE advertises the remote loopbacks back with labels of its own. It fits naturally when the customer carrier already runs BGP with the backbone.
- **Label Distribution Protocol (LDP) in the VRF**. The CSC-PE runs LDP on its VRF interface towards the CSC-CE, and the routes themselves come from an Interior Gateway Protocol (IGP) or static routes on that link.

Why put labels in BGP at all, when LDP exists for the job? The original standard for labels in BGP, RFC 3107 of May 2001 (RFC 8277 later replaced it), gives a reason that fits this link exactly. If two neighboring routers already speak BGP, the label can ride in the same UPDATE message as the route, and no other label protocol is needed ([RFC 3107 §2](https://www.rfc-editor.org/rfc/rfc3107.html#section-2)). One session then carries both, so a route and its label arrive together and leave together.

LDP is different. There are two protocols on the link, an IGP for the routes and LDP for the labels, and they can disagree, so a route can be present while its label is missing. (That comparison is the lesson's own reasoning.)

Either way, the CSC-PE ties three things together for each remote loopback:

1. the label it gave the CSC-CE,
2. the backbone VPN label for the route,
3. the backbone's own LDP label for the remote CSC-PE.

This is much like inter-AS option C, where two autonomous systems (ASes) swap labeled loopbacks over BGP-LU. RFC 4364 says so itself, calling option C "very similar" to the carrier's carrier procedures ([RFC 4364 §10](https://www.rfc-editor.org/rfc/rfc4364.html#section-10)). Here it happens inside a VRF.

On the wire, a BGP-LU route is an ordinary BGP UPDATE message. Its `MP_REACH_NLRI` attribute (RFC 4760) names the address family: Address Family Identifier (AFI) 1, IPv4, and Subsequent Address Family Identifier (SAFI) 4, labeled unicast. Each Network Layer Reachability Information (NLRI) entry is the prefix with a label in front of it. Here is the route `bb-pe1` sends `cc-ce1` in the card below, encoded as RFC 8277 §2.2 lays it out:

```figure
type: header
title: "BGP-LU NLRI for 10.9.0.2/32 with label 500 (AFI/SAFI 1/4)"
note: "Layout from RFC 8277 §2.2."
fields:
  - {name: Length, bits: 8, value: 56, about: "Bits after this field: 20 label + 3 reserved + 1 S + 32 prefix"}
  - {name: Label, bits: 20, value: 500, highlight: true, about: "The label cc-ce1 must put on packets for this prefix"}
  - {name: Rsrv, bits: 3, value: 0, about: "Set to zero, ignored on receipt"}
  - {name: S, bits: 1, value: 1, about: "Bottom of stack: must be sent as 1, and is ignored on receipt"}
  - {name: Prefix, bits: 32, value: 10.9.0.2, highlight: true, about: "As many bytes as the prefix length needs; a /32 needs all four"}
```

Without the Multiple Labels Capability, which lets one route carry several labels (RFC 8277 §2.1), a route carries exactly one label, as here.

```show
title: "Control plane: cc-pe2's loopback reaches cc-pe1 with labels"
text: Step through how cc-pe1 learns a labeled route to cc-pe2's loopback, with BGP-LU on both CSC links.
simplifies: One loopback, labels chosen for the example; the backbone's route reflector is left out.
stage:
  nodes:
    ccpe1: {at: [30, 140], kind: router, label: "cc-pe1"}
    ccce1: {at: [170, 140], kind: router, label: "cc-ce1"}
    bbpe1: {at: [320, 140], kind: router, label: "bb-pe1"}
    p: {at: [470, 140], kind: router, label: "p"}
    bbpe2: {at: [620, 140], kind: router, label: "bb-pe2"}
    ccce2: {at: [770, 140], kind: router, label: "cc-ce2"}
    ccpe2: {at: [920, 140], kind: router, label: "cc-pe2 10.9.0.2"}
  links: [ccpe1-ccce1, ccce1-bbpe1, bbpe1-p, p-bbpe2, bbpe2-ccce2, ccce2-ccpe2]
simulate:
  - caption: cc-ce2 learns cc-pe2's loopback 10.9.0.2/32 from its carrier's IGP, with cc-pe2's LDP label, and advertises it to bb-pe2 over BGP-LU in the VRF, with label 40.
    send:
      - {from: ccce2, to: bbpe2, label: "BGP-LU 10.9.0.2/32, label 40", color: "#1c7ed6", pdu: {proto: BGP UPDATE (LU in VRF), NLRI: 10.9.0.2/32, label: 40, next hop: cc-ce2}}
  - caption: bb-pe2 puts the route in the carrier's VRF and exports it as a VPNv4 route with VPN label 300 and the carrier's Route Target.
    send:
      - {path: [bbpe2, p, bbpe1], label: "VPNv4 10.9.0.2/32, label 300", color: "#1c7ed6", pdu: {proto: BGP UPDATE (VPNv4), NLRI: 10.9.0.2/32, label: 300, RT: carrier's RT, next hop: bb-pe2}, tag: [NLRI, label]}
  - caption: bb-pe1 imports it into the carrier's VRF and advertises it to cc-ce1 over BGP-LU, with a label of its own, 500.
    send:
      - {from: bbpe1, to: ccce1, label: "BGP-LU 10.9.0.2/32, label 500", color: "#1c7ed6", pdu: {proto: BGP UPDATE (LU in VRF), NLRI: 10.9.0.2/32, label: 500, next hop: bb-pe1}}
  - caption: cc-ce1 passes the route on in its carrier's network (BGP-LU, or IGP plus LDP), with label 61. cc-pe1 now has a labeled path to cc-pe2's loopback.
    send:
      - {from: ccce1, to: ccpe1, label: "10.9.0.2/32, label 61", color: "#1c7ed6"}
  - caption: Over that path, cc-pe1 and cc-pe2 open their own iBGP VPNv4 session, loopback to loopback, and exchange their own customers' routes. The backbone never sees those.
    send:
      - {path: [ccpe1, ccce1, bbpe1, p, bbpe2, ccce2, ccpe2], label: "iBGP VPNv4 (customer carrier)", color: "#2b8a3e", pdu: {proto: BGP OPEN (customer carrier), source address: cc-pe1 loopback, destination: 10.9.0.2, AFI/SAFI: VPNv4}}
```

```quiz
question: "In CSC, what does the CSC-PE have to do that a normal L3VPN PE does not?"
choices:
  - text: "Exchange labels with the CE on the VRF interface, and accept labeled packets there"
    correct: true
    why: "A normal PE gets plain IP from its CE. A CSC-PE runs BGP-LU or LDP in the VRF and switches labeled packets arriving on it."
  - text: "Run a separate IGP for each customer carrier"
    why: "The backbone runs one IGP. The customer carrier's IGP stays in its own network; only routes cross."
  - text: "Carry the customer carrier's VPNv4 routes in its own BGP"
    why: "That is exactly what CSC avoids. The customer carrier's VPNv4 routes run between its own PEs."
```

<details class="deeper"><summary>Going deeper: the two kinds of customer carrier in RFC 4364 §9</summary>

RFC 4364 §9 describes two cases, and they differ in what the customer carrier runs *inside* each city:

- **The customer carrier is an Internet Service Provider (ISP) without its own VPN service.** Its sites hold full Internet routes, which it exchanges between its sites with its own internal BGP. The backbone's VRF carries only its loopbacks, with labels, so that packets addressed to Internet destinations can cross the backbone labeled towards the far site's border router, without the backbone ever learning Internet routes.
- **The customer carrier is itself a BGP/MPLS VPN provider**, as in this lesson. Its PEs exchange VPNv4 routes with each other over the backbone, and its packets carry its own VPN label at the bottom of the stack.

There is also a difference in what the CE must do. If only the CE routers at a site run MPLS, RFC 4364 §9 lets them receive labels without giving any; then they must know all the external routes themselves, and a packet leaves the egress PE with one label fewer than it had when it entered the ingress PE. If every router at the site runs MPLS, as in this lesson, the CE must give a label for each internal route it sends, which is why `cc-ce2` hands `bb-pe2` label 40 and the stack stays the same depth at both ends.

The backbone does the same thing in both: it carries the customer carrier's internal routes in one VRF and switches labeled packets on the CSC-PE–CSC-CE link. The difference is only what the customer carrier puts *under* the label the backbone sees.

</details>

## The data plane: three labels in the backbone

Three labels sounds like a lot until you see whose each one is. As a picture (the lesson's own analogy, not from a standard), think of a letter in an envelope, inside a courier's pouch, inside a shipping container. Each carrier opens only the layer it packed. The same holds here: nobody reads a label that someone else's network put there for its own use.

Follow one packet of the customer carrier's own VPN customer, from `cc-pe1` to `cc-pe2`. Labels are those of the card above, plus the customer carrier's VPN label 16 and the backbone's LDP label 20.

```show
title: "One packet of the customer carrier's customer, hop by hop"
text: Each provider pushes and pops only its own labels.
simplifies: Penultimate Hop Popping is shown only where it changes the picture; labels are chosen for the example.
stage:
  nodes:
    ccpe1: {at: [30, 140], kind: router, label: "cc-pe1"}
    ccce1: {at: [170, 140], kind: router, label: "cc-ce1"}
    bbpe1: {at: [320, 140], kind: router, label: "bb-pe1"}
    p: {at: [470, 140], kind: router, label: "p"}
    bbpe2: {at: [620, 140], kind: router, label: "bb-pe2"}
    ccce2: {at: [770, 140], kind: router, label: "cc-ce2"}
    ccpe2: {at: [920, 140], kind: router, label: "cc-pe2"}
  links: [ccpe1-ccce1, ccce1-bbpe1, bbpe1-p, p-bbpe2, bbpe2-ccce2, ccce2-ccpe2]
simulate:
  - caption: cc-pe1 receives a packet from one of its own VPN customers. It pushes its own VPN label 16 (from cc-pe2) and the transport label 61 for cc-pe2's loopback.
    send:
      - {from: ccpe1, to: ccce1, label: "[61|16] IP", color: "#e8590c", pdu: {proto: MPLS + IP, transport label: 61, carrier VPN: "16, S=1"}}
  - caption: cc-ce1 swaps 61 for bb-pe1's label 500, learned over BGP-LU. The packet enters the backbone labeled.
    send:
      - {from: ccce1, to: bbpe1, label: "[500|16] IP", color: "#e8590c", pdu: {proto: MPLS + IP, transport label: 500, carrier VPN: "16, S=1"}, new: [transport label]}
  - caption: bb-pe1 looks up 500 in the carrier's VRF context and replaces it with two labels, the backbone VPN label 300 and the backbone LDP label 20 for bb-pe2. The carrier's label 16 stays at the bottom.
    send:
      - {from: bbpe1, to: p, label: "[20|300|16] IP", color: "#e8590c", pdu: {proto: MPLS + IP, backbone LDP: 20, backbone VPN: 300, carrier VPN: "16, S=1"}, new: [backbone LDP, backbone VPN]}
  - caption: p switches on 20 only. As the penultimate hop to bb-pe2 it pops it.
    send:
      - {from: p, to: bbpe2, label: "[300|16] IP", color: "#e8590c"}
  - caption: bb-pe2 maps its VPN label 300 to the route for 10.9.0.2/32 in the carrier's VRF, and swaps it for cc-ce2's label 40.
    send:
      - {from: bbpe2, to: ccce2, label: "[40|16] IP", color: "#e8590c", pdu: {proto: MPLS + IP, transport label: 40, carrier VPN: "16, S=1"}, new: [transport label]}
  - caption: cc-ce2 is the penultimate hop to cc-pe2 inside its own network, so it pops 40. cc-pe2 sees its own VPN label 16, pops it and routes the packet in the right customer's VRF.
    send:
      - {from: ccce2, to: ccpe2, label: "[16] IP", color: "#e8590c"}
```

```figure
type: stack
title: "The customer carrier's VPN packet, hop by hop"
layers:
  - {name: "Backbone LDP label", bytes: 4}
  - {name: "Backbone VPN label", bytes: 4}
  - {name: "Carrier transport label", bytes: 4}
  - {name: "Carrier VPN label", bytes: 4}
  - {name: IP, bytes: 20}
hops:
  - {at: "cc-pe1 → cc-ce1", values: {"Carrier transport label": "61", "Carrier VPN label": "16", IP: "customer"}, drop: ["Backbone LDP label", "Backbone VPN label"]}
  - {at: "cc-ce1 → bb-pe1", values: {"Carrier transport label": "500", "Carrier VPN label": "16", IP: "customer"}, drop: ["Backbone LDP label", "Backbone VPN label"]}
  - {at: "bb-pe1 → p", values: {"Backbone LDP label": "20", "Backbone VPN label": "300", "Carrier VPN label": "16", IP: "customer"}, drop: ["Carrier transport label"]}
  - {at: "p → bb-pe2", values: {"Backbone VPN label": "300", "Carrier VPN label": "16", IP: "customer"}, drop: ["Backbone LDP label", "Carrier transport label"]}
  - {at: "bb-pe2 → cc-ce2", values: {"Carrier transport label": "40", "Carrier VPN label": "16", IP: "customer"}, drop: ["Backbone LDP label", "Backbone VPN label"]}
  - {at: "cc-ce2 → cc-pe2", values: {"Carrier VPN label": "16", IP: "customer"}, drop: ["Backbone LDP label", "Backbone VPN label", "Carrier transport label"]}
```

RFC 4364 §9 describes this step from the PE's side. The PE, "rather than looking up the packet's IP destination address in a VRF, uses the packet's top MPLS label" to find the BGP next hop. It then replaces that one label with a tunnel label and a VPN label. That is `bb-pe1`'s step above. The RFC also adds a check on that top label, covered in the next section.

Inside the backbone the packet carries three labels:

- The bottom one, 16, belongs to the customer carrier. No backbone router ever reads it.
- The middle one is a normal backbone VPN label.
- The top one is a normal backbone LDP label.

The carrier's transport label (61, 500, 40) is the label that is **swapped at the CSC border**, never carried across. `bb-pe1` replaces it with the backbone's two labels, and `bb-pe2` puts a new one back.

```quiz
question: "How many labels does the customer carrier's VPN packet carry between bb-pe1 and p?"
choices:
  - text: "Two: the backbone's LDP and VPN labels"
    why: "The customer carrier's own VPN label, 16, is still at the bottom; the backbone never removes it."
  - text: "Three: the backbone's LDP label, the backbone's VPN label and the customer carrier's VPN label"
    correct: true
    why: "bb-pe1 replaced the carrier's transport label with two backbone labels, on top of the carrier's VPN label."
  - text: "Four: every label anyone has pushed so far"
    why: "The carrier's transport label was swapped away at bb-pe1, not kept under the new ones."
```

## The CSC-PE's label rules

A CSC-PE takes labeled packets from routers it doesn't manage, so RFC 4364 §9 gives it three rules
an ordinary PE never needs.

**Each customer carrier gets its own labels.** The PE must not give the same label to two CEs,
with two exceptions: the two CEs belong to exactly the same set of VRFs, or the PE keeps a separate
Incoming Label Map (ILM) for each CE. An ILM is the PE's table of "label in, action out". Without
this rule, label 500 could mean `10.9.0.2/32` in the regional carrier's VRF and something else
entirely in another carrier's VRF. The PE couldn't tell which one a packet meant.

**Check the top label.** When a labeled packet arrives from a CE, the PE must verify that the top
label is one it gave *that* CE. A plain IP packet from a CE can only reach the VRF its interface
belongs to. A labeled packet goes wherever its label points, so without the check one carrier could
send packets into another carrier's VRF just by guessing a label.

The standard's data plane security argument depends on this. It says an MPLS VPN protects data about as well as a Frame Relay or ATM network, but only under conditions. The first is that a backbone router accepts labeled packets over a link only if the link attaches to trusted systems, or the packets will leave the backbone before their lower labels are inspected.

The standard then states the rule precisely: discard a labeled packet unless its top label is one the router gave to that neighbor, or to a system beyond it. The authors add that it is a simple matter for border routers to refuse labeled packets this way, much simpler than refusing IP tunneled packets ([RFC 4364 §13.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-13.1)). An ordinary PE can meet the condition by refusing every labeled packet from a customer. A CSC-PE has to accept some, so it must look at each one.

**Replace one label with as many as the path needs.** The PE doesn't look at the IP header at all:
the top label alone tells it the BGP next hop. What happens next depends on where that next hop, the
far CSC-PE, is (RFC 4364 §9):

| Far CSC-PE is… | The top label is replaced by… |
|---|---|
| more than one hop away | two labels: the backbone's tunnel label and its VPN label, as on `bb-pe1` above |
| one hop away | possibly the VPN label alone (the RFC says "may") |
| this same PE (both cities attach to one backbone router) | nothing: the label is simply popped |

```show
title: The CSC-PE checks whose label it is
text: Step through two customer carriers on the same CSC-PE, one of them sending a label it was never given.
simplifies: Labels are chosen for the example; the backbone beyond bb-pe1 is one box.
stage:
  nodes:
    cca: {at: [60, 60], kind: router, label: "cc-ce1 (carrier A)"}
    ccb: {at: [60, 240], kind: router, label: "ccb-ce1 (carrier B)"}
    pe: {at: [340, 150], kind: router, label: "bb-pe1"}
    core: {at: [600, 150], kind: router, label: backbone}
  links: [cca-pe, ccb-pe, pe-core]
tables:
  "bb-pe1: labels it gave":
    columns: [label, given to, means]
    rows:
      - ["500", "cc-ce1 (carrier A)", "10.9.0.2/32 in VRF carrier-A"]
      - ["510", "ccb-ce1 (carrier B)", "10.20.0.2/32 in VRF carrier-B"]
simulate:
  - caption: bb-pe1 advertised label 500 only to carrier A's CSC-CE and label 510 only to carrier B's. Different carriers, different labels.
    ports: {pe:cca: {text: "gave 500", tone: info}, pe:ccb: {text: "gave 510", tone: info}}
  - caption: Carrier A sends a packet with label 500. bb-pe1 gave 500 to cc-ce1, so it swaps it for the backbone's two labels and forwards it.
    send:
      - {path: [cca, pe, core], label: "[500|16]", color: "#2b8a3e", pdu: {proto: MPLS, top label: "500", ingress: from cc-ce1}}
  - caption: Carrier B sends a packet with label 500, a label bb-pe1 never gave it. Without the check it would land in carrier A's VRF. RFC 4364 §9 says verify, so bb-pe1 drops it.
    send:
      - {path: [ccb, pe], label: "[500|...]", color: "#c92a2a", pdu: {proto: MPLS, top label: "500", ingress: from ccb-ce1}, drop: label not given to this CE}
    ports: {pe:ccb: {text: "500 not ours: drop", tone: warn}}
```

```quiz
question: "Why does a CSC-PE have to check the top label of every packet a CE sends, when an ordinary PE doesn't?"
choices:
  - text: "A labeled packet goes wherever its label points, so a carrier could reach another carrier's VRF by sending a label it wasn't given"
    correct: true
    why: "An unlabeled packet can only use its own interface's VRF; a label is a pointer into the PE's label table."
  - text: "Labels from a CE are always encrypted"
    why: "MPLS labels are never encrypted; they are 20-bit numbers in a 4-byte header."
  - text: "The CSC-PE must check every packet's IP destination as well"
    why: "It doesn't look at the IP header at all; the top label alone selects the next hop."
```

## Packet size: three labels on a full-size packet

Every MPLS label is a 4-byte label stack entry (RFC 3032 §2.1). The backbone link has to carry
all of them on top of the customer's packet. Take a 1,500-byte IP packet from one of the regional
carrier's VPN customers. On the regional carrier's own links it carries two labels, its transport
label and its VPN label: 1,508 bytes. Between `bb-pe1` and `p` it carries three: 1,512 bytes. Any
backbone link whose Maximum Transmission Unit (MTU) is 1,500 bytes can't carry it.

RFC 3032 §3 says a router that pushes a label may turn a packet that fitted into one that doesn't.
It gives the rules for that case:

- An IPv4 packet without the Don't Fragment bit is fragmented, or the router may silently discard it ([RFC 3032 §3.4](https://www.rfc-editor.org/rfc/rfc3032.html#section-3.4)).
- An IPv4 packet with the bit set gets an Internet Control Message Protocol (ICMP) "fragmentation
  needed" message back, if the router has a way to send one, so the sender's Path MTU Discovery can
  shrink its packets.

That "if" matters in CSC. The router that finds the packet too big is a backbone P router, and the sender is a
customer of the backbone's customer, so the P router has no route back to it. What it can do is send the error
onward along the same label path, and let the far end return it ([RFC 3032 §2.3.2](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.3.2)). If that fails anywhere on the way,
the user sees the classic symptom of an MTU fault: small packets pass, and large ones disappear without an error.

The clean answer is to size the backbone's links for the deepest stack they will carry. Where that
isn't possible, RFC 3032 §3.2 describes a "Maximum Initially Labeled IP Datagram Size". A PE
fragments an unlabeled packet above that size before labeling it, unless the packet's Don't Fragment bit is
set. The RFC's own example sets 1,488 bytes, so that up to three labels still fit a 1,500-byte link. The price is
extra fragments: packets that would have fitted everywhere may be split too.

## CSC and the inter-AS options side by side

CSC and the three inter-AS options of RFC 4364 §10 solve the same shape of problem: two networks'
MPLS joined at a border. You will meet all four in design reviews. In the inter-AS options the two
providers talk external BGP (eBGP), BGP between different ASes, at the border:

| | Inter-AS option A | Inter-AS option B | Inter-AS option C | CSC |
|---|---|---|---|---|
| relationship | two peer providers | two peer providers | two peer providers | one provider is the other's customer |
| what crosses the border | plain IPv4, one sub-interface per VPN | labeled VPNv4 routes over eBGP | labeled /32 loopbacks over eBGP (BGP-LU) | the customer carrier's internal routes, with labels, in a VRF |
| who holds the VPN routes | both border routers, in VRFs | both border routers | only the PEs (or their route reflectors) | only the customer carrier's own PEs |
| label swapped at the border | none: the border is unlabeled | the VPN label | the transport label to the egress PE | the customer carrier's transport label |
| where the VPN label comes from | each side's own PEs | re-allocated by each border router | the egress PE, over multihop eBGP | the customer carrier's egress PE, over its own iBGP |

Read the CSC column against option C: both swap a *transport* label at the border and leave the
VPN label, allocated by the far PE, untouched underneath. The difference is that in CSC the border
belongs to one provider and the labeled routes live in a VRF, so one backbone can serve many
customer carriers whose addresses overlap.

RFC 4364 lists the three inter-AS options in order of increasing scalability ([RFC 4364 §10](https://www.rfc-editor.org/rfc/rfc4364.html#section-10)), and the table shows
where that comes from. Each step leaves the border routers less to hold: first a VRF per VPN, then just the VPN
routes, then only loopbacks. CSC goes just as far as
option C: the border holds loopbacks only. In the lesson's own reading, what decides between them is the business relationship.
Peers use an inter-AS option. A carrier that buys transport from another is a customer, and customers live
in a VRF.

<details class="deeper"><summary>Going deeper: how other implementations build CSC</summary>

FRR can't build the labeled VRF link, as the next section explains, but other implementations can,
with either of the two label protocols.

- **Juniper Junos** documents both. A CSC-PE puts `labeled-unicast` under the BGP family of a VRF
  routing instance to send labels to the customer carrier's CE. The CE uses `labeled-unicast` in its
  BGP group to send labels back. Alternatively, LDP can run in a routing instance to advertise the
  labels. Junos also states the split of RFC 4364 §9 plainly. An Internet provider as customer
  doesn't need MPLS in its own network; a VPN provider as customer must run it in its regional
  networks (Juniper, "Carrier-of-Carrier VPNs").
- **Cisco** documents an LDP-based form, "MPLS VPN Carrier Supporting Carrier Using LDP and
  an IGP". The CSC-PE and CSC-CE exchange routes on the link with an IGP such as Open Shortest Path First (OSPF) or
  the Routing Information Protocol (RIP), or with static routes. The PE end of the link is in the customer's VRF. LDP runs
  on the same link, which must carry labeled packets. BGP is not supported on that link in this
  form. The same guide has a separate chapter, "MPLS VPN Carrier Supporting Carrier with BGP", for
  the labeled-BGP form (Cisco, MPLS: Inter-AS and CSC Configuration Guide, release 16).

Whichever protocol hands out the labels, the backbone side is unchanged: a VRF, VPNv4 routes with a
VPN label, and an LDP or segment routing path between the CSC-PEs.

</details>

## What FRR can and can't do

PYITE labs run FRRouting (FRR) 10.4 on the Linux kernel 6.8. A trial on 2026-12-06 found that neither standard way of giving labels to a CSC-CE works there:

- **BGP labeled unicast in a VRF is refused.** Entering `address-family ipv4 labeled-unicast` under `router bgp … vrf …` fails with `Only Unicast/Multicast/EVPN SAFIs supported in non-core instances.` The check is in FRR 10.4's `bgpd/bgp_vty.c`. In any BGP instance other than the default one, only unicast, multicast and Ethernet VPN (EVPN) are accepted. FRR runs BGP-LU only in the default instance, which is what the inter-AS option C lab uses.
- **LDP has no VRF support.** FRR's `ldpd` runs in the default VRF only. Its configuration command is plain `mpls ldp`, with no VRF argument. In the source it reads interfaces and talks to zebra for `VRF_DEFAULT` only (`ldpd/ldp_vty_cmds.c`, `ldpd/ldp_zebra.c`).

Without one of them the CSC-PE has no way to hand labels to the CSC-CE. The customer carrier's packets then can't keep their own VPN label across the backbone. That is why this topic is a reading. Everything around it is in labs: the L3VPN in `mpls-l3vpn`, and BGP-LU between ASes in `mpls-inter-as-option-c`. That lab shows a two-label stack, not three, because each PE there is one hop from its border router (next section).

```quiz
question: "Which part of a CSC design can't be built on FRR 10.4?"
choices:
  - text: "The backbone's VRF and VPNv4 routes"
    why: "Those work: the mpls-l3vpn labs build exactly that."
  - text: "The labeled link between CSC-CE and CSC-PE, because FRR runs neither BGP-LU nor LDP inside a VRF"
    correct: true
    why: "FRR refuses BGP-LU in a non-default BGP instance, and ldpd has no VRF support, so the CSC-PE can't exchange labels with the CSC-CE."
  - text: "The customer carrier's iBGP VPNv4 session between its own PEs"
    why: "That is an ordinary BGP session; it only needs a labeled path underneath, which is the missing piece."
```

## Seen in a running lab

No lab in this module builds CSC itself, but `mpls-inter-as-option-c` runs the same label
exchange. It uses BGP labeled unicast (BGP-LU) for loopbacks across a border, here between two ASes
instead of between a CSC-CE and a CSC-PE. The border router `asbr1`, in AS 65001, learns AS 65002's
loopbacks from `asbr2` with labels. It passes them on with labels of its own:

```text
asbr1# show bgp ipv4 labeled-unicast
     Network          Next Hop            Metric LocPrf Weight Path
 *>i 10.255.0.1/32    10.0.1.0                 0    100      0 i
 *>i 10.255.0.2/32    10.0.2.1                 0    100      0 i
 *>  10.255.0.5/32    10.0.3.1                               0 65002 i
 *>  10.255.0.6/32    10.0.3.1                               0 65002 i
...
asbr1# show bgp ipv4 labeled-unicast 10.255.0.6/32
BGP routing table entry for 10.255.0.6/32, version 4
Local label: 147
...
    10.0.3.1 from 10.0.3.1 (10.255.0.4)
      Origin IGP, valid, external, best (First path received)
      Remote label: 146
...
asbr1# show mpls table
...
 147            BGP   10.0.3.1  146
```

Follow `pe2`'s loopback `10.255.0.6`. `asbr2` gave label `146`. `asbr1` allocated its own `147`,
advertised that to its iBGP peers, and installed the swap `147 → 146` towards `asbr2`. That is
the CSC-PE's job in this lesson: one label received, one label given, a swap in between. At
`pe1` the VPN route then resolves through that labeled loopback:

```text
pe1# show ip route vrf cust-a 192.168.2.0/24
Routing entry for 192.168.2.0/24
  Known via "bgp", distance 200, metric 0, vrf cust-a, best
...
    10.255.0.6(vrf default) (recursive), label 16, weight 1
  *   10.0.1.1, via eth1(vrf default), label 147/16, weight 1
```

`16` is `pe2`'s VPN label at the bottom and `147` the BGP-LU label on top. `pe1` connects
directly to `asbr1`, so no LDP label is needed to reach it. With a P router in between, an LDP
label would sit on top, giving the three-label stack of the CSC data plane above.

## Reference

- [RFC 4364 §9](https://www.rfc-editor.org/rfc/rfc4364.html#section-9): carriers' carriers, both cases; a separate label (or label map) per CE, the top-label check, one-hop and same-PE cases (The CSC-PE's label rules)
- [RFC 4364 §4.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.1): VPN-IPv4 (VPNv4) routes and the Route Distinguisher
- [RFC 4364 §7, §10, §13.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-13.1): transit and stub VPNs; option C "very similar" to carriers' carriers, and the options in order of scalability; data plane security and the top-label condition
- [RFC 2547 §6, §8](https://www.rfc-editor.org/rfc/rfc2547.html#section-8): BGP/MPLS VPNs, E. Rosen and Y. Rekhter, Cisco, March 1999: a customer that is itself a provider, and the CE that supports MPLS
- [RFC 3107 §2](https://www.rfc-editor.org/rfc/rfc3107.html#section-2): the first standard for labels in BGP, May 2001 (replaced by RFC 8277): no other label protocol needed between adjacent BGP peers
- [RFC 8277](https://www.rfc-editor.org/rfc/rfc8277.html): BGP labeled unicast; §2.2, the labeled NLRI in the figure; §2.1, the Multiple Labels Capability
- [RFC 4760](https://www.rfc-editor.org/rfc/rfc4760.html): `MP_REACH_NLRI`, AFI and SAFI
- [RFC 5036](https://www.rfc-editor.org/rfc/rfc5036.html): LDP
- [FRR 10.4 source](https://github.com/FRRouting/frr/tree/stable/10.4): `bgpd/bgp_vty.c` (`address_family_ipv4_safi`, the non-core instance check), `ldpd/ldp_vty_cmds.c` and `ldpd/ldp_zebra.c` (default VRF only)
- [FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): VPN routes and their labels go to VPN neighbors in the default, non-VRF instance; `neighbor PEER maximum-prefix`, a limit on routes received from one peer (Check your understanding, question 4)
- [RFC 4364 §10](https://www.rfc-editor.org/rfc/rfc4364.html#section-10): inter-AS options a, b and c (side-by-side table)
- [RFC 3032 §2.1, §2.3.2, §3, §3.2, §3.4](https://www.rfc-editor.org/rfc/rfc3032.html#section-3): 4-byte label stack entries, sending an ICMP error along the label path, packets too big after a push, fragment or discard, Maximum Initially Labeled IP Datagram Size (MTU)
- [Juniper, Carrier-of-Carrier VPNs](https://networkingdocs.hpe.com/documentation/us/en/software/junos/vpn-l3/topics/topic-map/l3-vpns-carrier-carrier.html): labeled-unicast in a VRF routing instance, LDP in a routing instance, MPLS needed only for a VPN-provider customer
- [Cisco, MPLS VPN Carrier Supporting Carrier Using LDP and an IGP (IOS XE 16)](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/mp_ias_and_csc/configuration/xe-16/mp-ias-and-csc-xe-16-book/mpls-vpn-carrier-supporting-carrier-using-ldp-and-an-igp.html): IGP plus LDP on the CSC link, BGP not supported in that form

## Summary

- Carrier supporting carrier (CSC) is an L3VPN whose customer is itself a carrier. The backbone's VRF
  holds only that carrier's internal routes, a few dozen loopbacks and links.
- The customer carrier's own customer routes stay in BGP sessions between its own PEs. The backbone
  never sees them.
- What makes CSC different from a normal L3VPN is the labeled link between the CSC-CE and the CSC-PE.
  Labels cross it with BGP labeled unicast or with LDP, inside the VRF.
- At the border the CSC-PE replaces the carrier's transport label with two backbone labels. In the
  backbone the packet carries three labels, and the carrier's VPN label stays untouched at the bottom.
- The CSC-PE must check that the top label of a packet from a CE is one it gave that CE. Without the
  check, one carrier could reach another carrier's VRF by guessing a label.
- Three labels make a 1,500-byte packet 1,512 bytes long, so the backbone's links must be sized for the
  deepest stack they carry.
- CSC swaps a transport label at the border, as inter-AS option C does. In CSC one provider is the
  other's customer, so the labeled routes live in a VRF.
- FRR 10.4 can't build the labeled link: it refuses BGP labeled unicast in a VRF, and its LDP runs only
  in the default VRF.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Carrier supporting carrier (CSC) | An L3VPN whose customer is itself a carrier; also called carrier's carrier | The idea: carry the carrier's loopbacks, not its customers |
| Customer carrier | The carrier that buys the VPN and runs its own MPLS on top of it | The idea: carry the carrier's loopbacks, not its customers |
| Stub VPN | A VPN that has only routes of its own | The idea: carry the carrier's loopbacks, not its customers |
| Transit VPN | A VPN that passes on routes it received from third parties | The idea: carry the carrier's loopbacks, not its customers |
| CSC-PE | The backbone's PE router that faces the customer carrier | How labels cross between CSC-CE and CSC-PE |
| CSC-CE | The customer carrier's router that faces the backbone | How labels cross between CSC-CE and CSC-PE |
| BGP labeled unicast (BGP-LU) | An ordinary BGP route with a label in front of the prefix (AFI 1, SAFI 4) | How labels cross between CSC-CE and CSC-PE |
| Transport label | The label that leads to the far PE; the carrier's one is replaced at the CSC border | The data plane: three labels in the backbone |
| Incoming Label Map (ILM) | The PE's table of "label in, action out" | The CSC-PE's label rules |
| Maximum Initially Labeled IP Datagram Size | The size above which a PE fragments a packet before labeling it, so that the labels still fit | Packet size: three labels on a full-size packet |

## Check your understanding

1. A customer carrier is an Internet provider with no VPN customers. Its PEs exchange full Internet routes over iBGP. What travels in the backbone's VRF, and how many labels does an Internet packet carry inside the backbone?

   <details class="deeper"><summary>Answer</summary>

   The VRF carries only the Internet provider's internal routes: its routers' loopbacks and links. Its full Internet table stays in its own iBGP. An Internet packet is labeled towards the far border router's loopback; `bb-pe1` replaces that transport label with the backbone's LDP and VPN labels, so between `bb-pe1` and `p` it carries two labels. There is no customer-carrier VPN label underneath, because an Internet provider has no VPNs (RFC 4364 §9).

   </details>

2. Compare CSC with inter-AS option C. Which label is swapped at the border in each, and where does the VPN label come from?

   <details class="deeper"><summary>Answer</summary>

   In both, a *transport* label is swapped at the border and the VPN label underneath is the one the far PE allocated. In option C the border routers swap the BGP-LU label for the egress PE's /32 loopback, and the VPN label comes over multihop eBGP between the PEs or their route reflectors. In CSC the CSC-PE swaps the customer carrier's transport label for two backbone labels, and the customer carrier's VPN label comes over its own iBGP between its own PEs.

   </details>

3. RFC 4364 §9 says a PE must check that the top label of a packet from a CE is one it gave that CE. What could go wrong without the check if the backbone sells CSC to two customer carriers?

   <details class="deeper"><summary>Answer</summary>

   Labels are pointers into the CSC-PE's label table. Without the check, carrier B could put a label that was given to carrier A on its packets, and the CSC-PE would switch them into carrier A's VRF and on into carrier A's network: traffic injected into another customer's network without ever being routed there.

   </details>

4. The backbone carrier wants to limit how many loopbacks a customer carrier may advertise. Where would it apply that limit?

   <details class="deeper"><summary>Answer</summary>

   On the CSC-PE, on its BGP-LU (or IGP and LDP) session with the CSC-CE, inside the VRF: a prefix filter that accepts only the agreed loopbacks, or a limit on the number of routes received from that peer, such as FRR's `neighbor PEER maximum-prefix NUMBER`, which tears the session down when the number is exceeded. Those routes are the only state the customer carrier puts into the backbone.

   </details>

## Where you'll see this

- `mpls-inter-as-option-c`: BGP labeled unicast for loopbacks between two ASes, and a two-label stack crossing a border, the closest lab to CSC.
- `mpls-l3vpn-bgp-free-core` and the `mpls-l3vpn` series: the backbone VRF, VPNv4 routes and VPN labels CSC builds on.
- `mpls-reading-l3vpn-architecture`: Route Distinguishers (RDs), Route Targets (RTs) and the L3VPN model from RFC 4364, where §9 defines CSC.
