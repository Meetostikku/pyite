# MPLS basics

A service provider's core is a few dozen routers that carry traffic for thousands of customers.
Multiprotocol Label Switching (MPLS) is how most of those cores forward: on a short number stuck
in front of each packet, rather than on its Internet Protocol (IP) address. This module builds an MPLS core and then
runs private customer networks across it. This lesson comes first: the ideas and the words, with
no commands.

## The problem: every router looks at everything

In plain IP routing, every router on the path reads the destination address and looks it up in a
full routing table. In a provider's core that has two costs.

First, every core router must know every destination: all of its customers' routes, and often the
whole Internet table, close to a million Border Gateway Protocol (BGP) routes. Second, the
destination address is the only thing a router can act on. Two customers who both use
`192.168.1.0/24` can't share a core that only sees addresses.

What the core really needs to know is much simpler: "which exit of my network is this packet
heading for?" MPLS lets the edge answer that question once and write the answer on the packet.

## A label: a sticky note on the packet

When a packet enters the core, the first router puts a 4-byte **label** in front of the IP header,
between it and the Ethernet header. Every router after that forwards on the label alone. It never
opens the IP header.

Think of a parcel hub. The first depot reads the full address once and sticks on a route code,
"belt 17". Every sorting belt after that only reads "belt 17"; it doesn't care what street the parcel is
going to.

```figure
type: header
title: "MPLS label stack entry (RFC 3032 §2.1)"
fields:
  - {name: "Label", bits: 20, highlight: true, about: "the number routers forward on; 0 to 15 are reserved"}
  - {name: "Traffic Class", bits: 3, short: TC, about: "priority for quality of service (called Experimental before RFC 5462)"}
  - {name: "Bottom of Stack", bits: 1, short: S, highlight: true, about: "1 on the last label, 0 when another label sits below"}
  - {name: "Time to Live", bits: 8, short: TTL, about: "counted down at each hop so loops die out"}
```

| Field | Size | What it's for |
|---|---|---|
| Label | 20 bits | the number routers forward on: 0 to 1,048,575; 0–15 are reserved |
| TC | 3 bits | Traffic Class (TC): the packet's priority, for quality of service |
| S | 1 bit | bottom of stack: 1 on the last label, so a packet can carry several |
| TTL | 8 bits | Time to Live (TTL), counted down at each hop like the IP one, so loops die out |

A packet can carry more than one label, a **label stack**. Routers only look at the top one. You'll
need that for Virtual Private Networks (VPNs), later in this lesson.

## Push, swap, pop

The routers have names for their roles. A **Label Edge Router (LER)** sits at the edge, where IP
packets enter and leave the core. In provider networks it's called a **Provider Edge (PE)** router.
A **Label Switching Router (LSR)** forwards inside the core, and providers call it a **P** router.

Each router does one of three things to the top label:

- **push**: add a label (the ingress PE, where the packet enters);
- **swap**: replace the label with another one and send it on (each P router);
- **pop**: remove the label (at or near the exit).

Labels are **local**: each router picks its own numbers for the destinations it knows. So the
label changes at every hop, and that's why the P routers swap rather than pass it on unchanged.

```mermaid
flowchart TD
  A["pe1 · push 17<br/>IP packet for 10.255.0.4"] --> B["p1 · swap 17 → 22"]
  B --> C["p2 · swap 22 → 30"]
  C --> D["pe2 · pop 30<br/>IP lookup, deliver"]
```

The path the labels trace from one PE to another is a **Label Switched Path (LSP)**. An LSP runs in
one direction only: the way back is a second LSP, with labels of its own.

## Tables: who decided which label?

A router keeps two label tables, and the labs show both.

- The **Label Information Base (LIB)** holds every label binding the router has heard of: its own
  for each destination, and the ones each neighbour has offered.
- The **Label Forwarding Information Base (LFIB)** holds only what it uses: "label 22 in, swap to
  30, send out of eth2 to p2". It's built from the LIB plus the routing table's best next hop.

A destination that gets one label, a set of packets all forwarded the same way, is a **Forwarding
Equivalence Class (FEC)**. In this module a FEC is almost always one PE's loopback address, such as
`10.255.0.4/32`.

## LDP: neighbours agreeing on labels

Somebody has to hand the labels out. The **Label Distribution Protocol (LDP)** does it between
neighbours. Each router finds its neighbours with Hello messages, opens a Transmission Control
Protocol (TCP) session to each one, then announces "for `10.255.0.4/32`, send me label 22".

LDP doesn't choose paths. The Interior Gateway Protocol (IGP), here Intermediate System to
Intermediate System (IS-IS), has already chosen them. LDP only attaches labels to the paths the IGP
picked. That's why an MPLS core always runs an IGP underneath, and why LDP and the IGP must agree:
if the IGP sends traffic over a link where LDP isn't up yet, packets arrive with no label to swap
and are dropped.

```mermaid
sequenceDiagram
  participant P1 as p1
  participant P2 as p2
  participant PE2 as pe2
  PE2->>P2: for 10.255.0.4, send me label 3 (pop)
  P2->>P1: for 10.255.0.4, send me label 22
  Note over P1,PE2: labels flow upstream, traffic flows downstream
```

## Penultimate hop popping

Look at the last hop in the diagram above. pe2 asks p2 for label 3, which is a reserved value,
**implicit null**. It means "don't send me a label at all: pop it before it reaches me".

That's **Penultimate Hop Popping (PHP)**: the router before the last one pops the label. The exit
PE then does a single IP lookup instead of a label lookup followed by an IP lookup. Saving one
lookup mattered on older hardware, and it's still the default.

The cost is that the priority bits in the label go with it. If the exit PE needs them, it can ask
for **explicit null**, label 0 for IPv4: the label stays on, carrying its TC bits, and the exit pops
it itself. The first lab compares the two.

## Why a label-switched core needs no BGP

Now the payoff. The PEs learn customer and Internet routes with BGP, but the next hop of each of
those routes is the far PE's loopback, say `10.255.0.4`. The ingress PE pushes the label of the LSP
to that loopback, and the P routers swap labels all the way there.

The P routers only need routes and labels for the PE loopbacks: a few dozen entries. They don't run
BGP at all. This is the **BGP-free core**, and it's the main reason providers adopted MPLS.

## L3VPN: many customers, one core

A **Layer 3 Virtual Private Network (L3VPN)** is a private routed network that a provider sells to a
customer, connecting their sites across the shared core. Two customers' networks must stay apart
even when they use the same private addresses, which is common.

The pieces of the picture:

- **Customer Edge (CE)**: the customer's own router at each site. It runs ordinary routing with the
  PE and knows nothing about MPLS.
- **Virtual Routing and Forwarding (VRF)**: a separate routing table inside the PE, one per
  customer. The interface facing customer A belongs to VRF A, so A's routes never land in B's
  table. It's like a building with a separate post room for each company.

```mermaid
flowchart TD
  CEA1["ce-a1 · site A1"] --> V1["pe1 · VRF cust-a"]
  CEB1["ce-b1 · site B1"] --> W1["pe1 · VRF cust-b"]
  V1 --> CORE["shared MPLS core:<br/>p1, p2"]
  W1 --> CORE
  CORE --> V2["pe2 · VRF cust-a"]
  CORE --> W2["pe2 · VRF cust-b"]
```

## Route Distinguisher and Route Target

The PEs carry VPN routes between them with BGP extended for more address types, **Multiprotocol
BGP (MP-BGP)**. That raises two questions.

**How does BGP keep two copies of 192.168.1.0/24 apart?** With a **Route Distinguisher (RD)**, an
8-byte value written in front of the prefix: `10.255.0.1:100:192.168.1.0/24` and
`10.255.0.1:200:192.168.1.0/24` are now different routes. The RD only makes routes unique. It says
nothing about where a route goes.

**Which VRF should a received route go into?** That's the job of the **Route Target (RT)**, a tag
attached to the route, such as `RT:65000:100`. A VRF **exports** its routes with one or more RTs and
**imports** every route carrying an RT on its import list.

| | Route Distinguisher | Route Target |
|---|---|---|
| Question it answers | "is this the same route?" | "who should get this route?" |
| Where it lives | part of the prefix | a tag on the route (an extended community) |
| Example | `10.255.0.1:100` | `65000:100` |

Because the RT is a list, not a single tag, you can build more than full meshes. A hub VRF imports
every spoke's RT while spokes import only the hub's; a shared-services VRF can be imported by every
customer while the customers still can't reach each other. The third lab builds both.

## Two labels on the wire

An L3VPN packet crossing the core carries a stack of two labels:

- the **outer** (transport) label gets it to the right PE, swapped hop by hop, from LDP;
- the **inner** (VPN) label tells that PE which VRF the packet belongs to. The far PE chose it and
  advertised it with the VPN route in MP-BGP.

The P routers only ever see the outer label. After PHP removes it on the last hop, the exit PE sees
the VPN label, picks the VRF, pops it and does an IP lookup in that customer's table.

```mermaid
block-beta
  columns 1
  a["Ethernet header"]
  b["outer label 17 · S=0 · to pe2"]
  c["inner label 80 · S=1 · VRF cust-a"]
  d["IP packet 192.168.1.10 → 192.168.2.10"]
```

Each label adds 4 bytes, so a full 1,500-byte customer packet with two labels needs 1,508 bytes on
the core's links. If the core's Maximum Transmission Unit (MTU) is too small, big packets fail while
pings still work: a classic fault in the troubleshooting lab.

## Check your understanding

1. p1 receives a packet with label 22 and swaps it to 30. Why doesn't it simply keep label 22?

   <details class="deeper"><summary>Answer</summary>

   Labels are local: 22 is the number p1 asked for, and the next router, p2, picked its own number,
   30, for the same destination. Each router only understands the labels it handed out itself.

   </details>

2. A P router has no BGP and no customer routes. How does it forward a packet for a customer's
   `192.168.2.10`?

   <details class="deeper"><summary>Answer</summary>

   It never reads that address. It swaps the outer label of the LSP to the exit PE's loopback. Only
   the PEs know customer routes.

   </details>

3. Two customers both use `192.168.1.0/24`. Which value keeps the two routes apart in BGP, and which
   one decides which VRF each lands in?

   <details class="deeper"><summary>Answer</summary>

   The Route Distinguisher makes them two different routes. The Route Target decides which VRF
   imports each.

   </details>

4. The exit PE asks for implicit null. Which router pops the transport label, and how many labels
   does the exit PE receive on an L3VPN packet?

   <details class="deeper"><summary>Answer</summary>

   The router before it pops the transport label (PHP), so the exit PE receives one label: the VPN
   label it chose itself.

   </details>

## Where you'll see this

- `mpls-ldp`: labels, push, swap and pop, the LIB and LFIB, LDP sessions, PHP and explicit null.
- `mpls-l3vpn`: VRFs, the RD and RT, MP-BGP VPN routes and the two-label stack.
- `mpls-l3vpn-topologies`: Route Target policy for hub-and-spoke, extranet and shared services.
- `mpls-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
- `srmpls-segment-routing-prefix-node-sids`: the same labels, handed out without LDP.
