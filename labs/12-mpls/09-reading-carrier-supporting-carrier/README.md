# Carrier supporting carrier: a VPN for another provider

A national provider runs a large Multiprotocol Label Switching (MPLS) backbone and sells Layer 3 Virtual Private Networks (L3VPNs) to companies. One of its customers is not a company but a smaller provider, a regional carrier with sites in three cities and no fibre between them. The regional carrier wants to run its own MPLS network, with its own VPN customers, as if those cities were joined by its own links. The national provider's answer is **carrier supporting carrier (CSC)**, also called carrier's carrier: an L3VPN whose customer is itself a carrier. It is defined in Request for Comments (RFC) 4364 §9, the same standard as the L3VPN you know.

The names are a mouthful. The backbone's router facing the customer carrier is the Carrier Supporting Carrier Provider Edge (CSC-PE), and the customer carrier's router facing it is the Carrier Supporting Carrier Customer Edge (CSC-CE). Here they all are once:

| Name | Who | Here |
|---|---|---|
| backbone carrier | sells the VPN | the national provider |
| customer carrier | buys it, and runs its own MPLS on top | the regional carrier |
| CSC-PE | the backbone's Provider Edge (PE) router facing the customer carrier | `bb-pe1`, `bb-pe2` |
| CSC-CE | the customer carrier's Customer Edge (CE) router facing the backbone | `cc-ce1`, `cc-ce2` |
| customer carrier PE | the customer carrier's own PE, where its customers attach | `cc-pe1`, `cc-pe2` |

## The idea: carry the carrier's loopbacks, not its customers

An ordinary L3VPN would carry every route the customer has in the backbone's Virtual Routing and Forwarding (VRF) instance. For a carrier, that could be the whole Internet routing table, or the routes of hundreds of VPN customers, which the backbone has no wish to hold.

CSC carries far less. The backbone's VRF holds only the customer carrier's **internal** routes: its routers' loopbacks and links. The customer carrier's own customer routes stay in its own Border Gateway Protocol (BGP) sessions, between its own PEs, running over the backbone like over a long cable. For that to work, the customer carrier's Internet Protocol (IP) packets must cross the backbone **with labels**, so that the customer carrier's PEs can keep their own VPN labels on them end to end. That is the one thing that makes CSC different from a normal L3VPN: the link between CSC-CE and CSC-PE is labelled.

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
  ccce1 -- "labelled link in VRF" --- bbpe1
  bbpe2 -- "labelled link in VRF" --- ccce2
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
  - caption: The carrier's thousands of customer routes never touch the backbone's tables. Its own PEs exchange them over iBGP, end to end, inside labelled packets the backbone just switches.
    send:
      - {path: [ccce, pe, core], label: "labelled packets", color: "#e8590c"}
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

For each loopback the customer carrier advertises, the CSC-PE must hand back a label, and the CSC-CE must use it. Two ways are standard:

- **BGP labeled unicast** (BGP-LU, RFC 8277) between CSC-CE and CSC-PE, **inside the VRF**. The CSC-CE advertises its carrier's loopbacks with labels; the CSC-PE advertises the remote loopbacks back with labels of its own. This is the usual choice when the customer carrier already runs BGP with the backbone.
- **LDP in the VRF**. The CSC-PE runs the Label Distribution Protocol (LDP) on its VRF interface towards the CSC-CE, and the customer carrier's Interior Gateway Protocol (IGP) routes are redistributed into the VRF's BGP.

Either way, the CSC-PE ties three things together for each remote loopback: the label it gave the CSC-CE, the backbone VPN label for the route, and the backbone's own LDP label for the remote CSC-PE. It is the same machinery as inter-AS option C, but inside a VRF.

```show
title: "Control plane: cc-pe2's loopback reaches cc-pe1 with labels"
text: Step through how cc-pe1 learns a labelled route to cc-pe2's loopback, with BGP-LU on both CSC links.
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
  - caption: cc-ce1 passes the route on in its carrier's network (BGP-LU, or IGP plus LDP), with label 61. cc-pe1 now has a labelled path to cc-pe2's loopback.
    send:
      - {from: ccce1, to: ccpe1, label: "10.9.0.2/32, label 61", color: "#1c7ed6"}
  - caption: Over that path, cc-pe1 and cc-pe2 open their own iBGP VPNv4 session, loopback to loopback, and exchange their own customers' routes. The backbone never sees those.
    send:
      - {path: [ccpe1, ccce1, bbpe1, p, bbpe2, ccce2, ccpe2], label: "iBGP VPNv4 (customer carrier)", color: "#2b8a3e", pdu: {proto: BGP OPEN (customer carrier), source address: cc-pe1 loopback, destination: 10.9.0.2, AFI/SAFI: VPNv4}}
```

```quiz
question: "In CSC, what does the CSC-PE have to do that a normal L3VPN PE does not?"
choices:
  - text: "Exchange labels with the CE on the VRF interface, and accept labelled packets there"
    correct: true
    why: "A normal PE gets plain IP from its CE. A CSC-PE runs BGP-LU or LDP in the VRF and switches labelled packets arriving on it."
  - text: "Run a separate IGP for each customer carrier"
    why: "The backbone runs one IGP. The customer carrier's IGP stays in its own network; only routes cross."
  - text: "Carry the customer carrier's VPNv4 routes in its own BGP"
    why: "That is exactly what CSC avoids. The customer carrier's VPNv4 routes run between its own PEs."
```

<details class="deeper"><summary>Going deeper: the two kinds of customer carrier in RFC 4364 §9</summary>

RFC 4364 §9 describes two cases, and they differ in what the customer carrier runs *inside* each city:

- **The customer carrier is an Internet Service Provider (ISP) without its own VPN service.** Its sites hold full Internet routes, which it exchanges between its sites with its own internal BGP. The backbone's VRF carries only its loopbacks, with labels, so that packets addressed to Internet destinations can cross the backbone labelled towards the far site's border router, without the backbone ever learning Internet routes.
- **The customer carrier is itself a BGP/MPLS VPN provider**, as in this lesson. Its PEs exchange VPNv4 routes with each other over the backbone, and its packets carry its own VPN label at the bottom of the stack.

The backbone does the same thing in both: it carries the customer carrier's internal routes in one VRF and switches labelled packets on the CSC-PE–CSC-CE link. The difference is only what the customer carrier puts *under* the label the backbone sees.

</details>

## The data plane: three labels in the backbone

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
  - caption: cc-ce1 swaps 61 for bb-pe1's label 500, learned over BGP-LU. The packet enters the backbone labelled.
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

Inside the backbone the packet carries three labels. The bottom one, 16, belongs to the customer carrier and is never read by any backbone router. The middle one is a normal backbone VPN label, and the top one a normal backbone LDP label. The carrier's transport label (61, 500, 40) is the label that is **swapped at the CSC border**, never carried across: `bb-pe1` replaces it with the backbone's two labels, and `bb-pe2` puts a new one back.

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

## What FRR can and can't do

PYITE labs run FRRouting (FRR) 10.4 on the Linux kernel 6.8. A trial on 2026-12-06 found that neither standard way of giving labels to a CSC-CE works there:

- **BGP labeled unicast in a VRF is refused.** Activating a neighbor for `address-family ipv4 labeled-unicast` under `router bgp … vrf …` fails with `Only Unicast/Multicast/EVPN SAFIs supported in non-core instances`. FRR runs BGP-LU only in the default instance, which is what the inter-AS option C lab uses.
- **LDP has no VRF support.** FRR's `ldpd` runs in the default VRF only; there is no `mpls ldp vrf …`.

Without one of them the CSC-PE has no way to hand labels to the CSC-CE, so the customer carrier's packets can't keep their own VPN label across the backbone. That is why this topic is a reading. Everything around it is in labs: the L3VPN in `mpls-l3vpn`, BGP-LU between ASes in `mpls-inter-as-option-c`, and the three-label stack in the same place.

```quiz
question: "Which part of a CSC design can't be built on FRR 10.4?"
choices:
  - text: "The backbone's VRF and VPNv4 routes"
    why: "Those work: the mpls-l3vpn labs build exactly that."
  - text: "The labelled link between CSC-CE and CSC-PE, because FRR runs neither BGP-LU nor LDP inside a VRF"
    correct: true
    why: "FRR refuses BGP-LU in a non-default BGP instance, and ldpd has no VRF support, so the CSC-PE can't exchange labels with the CSC-CE."
  - text: "The customer carrier's iBGP VPNv4 session between its own PEs"
    why: "That is an ordinary BGP session; it only needs a labelled path underneath, which is the missing piece."
```

## Reference

- [RFC 4364 §9](https://www.rfc-editor.org/rfc/rfc4364#section-9): carriers' carriers, both cases
- [RFC 8277](https://www.rfc-editor.org/rfc/rfc8277): BGP labeled unicast
- [RFC 5036](https://www.rfc-editor.org/rfc/rfc5036): LDP
- [FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): labeled unicast in the default instance only

## Check your understanding

1. A customer carrier is an Internet provider with no VPN customers. Its PEs exchange full Internet routes over iBGP. What travels in the backbone's VRF, and how many labels does an Internet packet carry inside the backbone?
2. Compare CSC with inter-AS option C. Which label is swapped at the border in each, and where does the VPN label come from?
3. Why must the CSC-PE refuse plain IP packets from the CSC-CE for destinations it only knows as labelled routes? Think about what the CSC-CE's customers' addresses would look like to the backbone.
4. The backbone carrier wants to limit how many loopbacks a customer carrier may advertise. Where would it apply that limit?

## Where you'll see this

- `mpls-inter-as-option-c`: BGP labeled unicast for loopbacks between two ASes, and a two-label stack crossing a border, the closest lab to CSC.
- `mpls-l3vpn-bgp-free-core` and the `mpls-l3vpn` series: the backbone VRF, VPNv4 routes and VPN labels CSC builds on.
- `mpls-reading-l3vpn-architecture`: Route Distinguishers (RDs), Route Targets (RTs) and the L3VPN model from RFC 4364, where §9 defines CSC.
