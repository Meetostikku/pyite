# Under the hood: the hosts that build a VPC

## Introduction

**Where the module stands.** `cloud-design-primer` told this module's story: one Virtual Private Cloud (VPC) grows into many, and the
address plan is the decision that can't be redone. In every lab so far, one node played a whole VPC: the VPC
router held the route tables, the security groups and the `/32` per virtual machine (VM). A real provider has no
such box.

**The problem.** Your VPC's VMs are spread over many servers in a data center,
next to other customers' VMs, and the network between those servers knows nothing about your addresses. The VPC
exists as software on every server that runs one of your VMs.

**Where the sources came from.** Providers rarely describe that software. Two did, in peer-reviewed papers: Microsoft's **VFP** (Virtual
Filtering Platform), the virtual switch on Azure's hosts, in 2017, and Google's **Andromeda**, the network
virtualization stack of Google Cloud, in 2018, both at the same networked systems conference. How each system came
about is told in a fold inside the Part that teaches it (Part 2 for VFP, Part 4 for Andromeda), because the
story needs the mechanism first.

**Where this lesson fits.** This is the second reading of the cloud design module, after `cloud-design-primer`.
It asks what a real provider runs in place of the labs' VPC router. The `zones` series follows, and its last lab,
`overlay-hosts`, spreads one VPC over two hosts with an overlay, as an analogy for what this reading describes.

## Before you start

- `cloud-design-primer`: how one route travels from OpenTofu through [moto](https://docs.getmoto.org/en/latest/index.html), a mock of the application programming
  interface (API) of Amazon Web Services (AWS), and `cloudsync`, the labs' reconciler, to a Linux command on the
  router of a VPC. This reading asks what a real provider runs in place of that VPC router.
- `platform-reading-cloud`: a network with no layer 2, and the mapping-service picture.
- `dc-evpn-vxlan-l2`: the idea of an overlay, packets wrapped in an outer header to cross a fabric that doesn't
  know the inner addresses. There the wrapping is Virtual Extensible LAN (VXLAN), and Ethernet VPN (EVPN)
  tells each switch where an address lives.

## The big picture

AWS has published how its **Nitro System** splits a server
into the part that runs your instance and cards that handle its I/O, networking included. This reading takes
each source as far as it goes, and says where it stops.

The papers describe the systems as they were when they
were written; the providers may have changed them since.

```show
title: "Your VPC is software on the hosts"
text: "Simulated: two of your VMs on two different servers, next to another customer's VM with the same address."
simplifies: "Two hosts and one physical network stand for a data center; the rules each switch applies are one step."
stage:
  nodes:
    vm1: {at: [80, 60], kind: host, label: "your vm1 10.1.0.4"}
    other: {at: [80, 300], kind: host, label: "other customer 10.1.0.4"}
    ha: {at: [360, 180], kind: switch, label: "host A: virtual switch"}
    fab: {at: [620, 180], kind: router, label: "physical network"}
    hb: {at: [880, 180], kind: switch, label: "host B: virtual switch"}
    vm2: {at: [880, 360], kind: host, label: "your vm2 10.1.0.5"}
  links: [vm1-ha, other-ha, ha-fab, fab-hb, hb-vm2]
tables:
  "what each piece sees":
    columns: [piece, sees]
    rows: []
simulate:
  - caption: "vm1 sends a packet to vm2, 10.1.0.5. It reaches host A's virtual switch, not a router."
    send: [{from: vm1, to: ha, label: "to 10.1.0.5", color: "#e8590c"}]
    tables: {"what each piece sees": {set: [["vm1", "10.1.0.4 to 10.1.0.5"]]}}
  - caption: "Host A's switch applies your VPC's rules, looks up which host has 10.1.0.5, and wraps the packet in an outer header addressed to host B."
    ports: {ha:fab: {text: "wrapped", tone: info}}
    tables: {"what each piece sees": {set: [["host A", "your VPC's rules"]]}}
  - caption: "The physical network carries it from host A to host B. It sees only the two hosts' addresses, never 10.1.0.4 or 10.1.0.5."
    send: [{path: [ha, fab, hb], label: "host A to host B", color: "#1c7ed6"}]
    tables: {"what each piece sees": {set: [["physical network", "host A to host B"]]}}
  - caption: "Host B's switch unwraps it, checks vm2's inbound rules and delivers it."
    send: [{from: hb, to: vm2, label: "to 10.1.0.5", color: "#e8590c"}]
    tables: {"what each piece sees": {set: [["vm2", "10.1.0.4 to 10.1.0.5"]]}}
  - caption: "In the end the other customer's VM, with the same 10.1.0.4 on the same host, saw nothing: the VPC existed only in the switches' rules."
    tables: {"what each piece sees": {set: [["other customer", "nothing"]]}}
```

## Concepts for this lesson

- **Host-based SDN.** Software-defined networking (SDN) where the policy (routes, filters, address translation)
  runs in software on each server that hosts VMs, programmed by central controllers. The physical network
  between servers stays simple and fast.
- **Virtual switch.** The software on a host that connects its VMs' virtual network interfaces to each other
  and to the physical network interface, and applies the policy on the way.
- **Customer Address (CA) and Provider Address (PA).** VFP's terms: the address a VM has inside your VPC, and
  the address of the physical host it runs on. Many customers can use the same customer address; provider
  addresses are unique in the data center.
- **Encapsulation.** Wrapping a packet addressed with customer addresses inside an outer header addressed with
  provider addresses, so the physical network can carry it. The receiving host removes the outer header.
- **Mapping service.** The lookup that answers "which host has customer address 10.1.0.5 in VPC X?". VFP's paper
  calls it a directory system.
- **Flow cache.** A table of decisions already made for each connection, so later packets skip the full rule
  lookup.
- **Controller.** A program that holds the desired state of many hosts and programs them, as `cloudsync` does
  for the lab's nodes.

## Part 1 — A virtual switch on every host

**Why.** A VPC needs per-customer routing tables, stateful filters per VM, load balancing, metering for billing.
Putting all of that into the data center's core routers would mean millions of customer rules in hardware
built for fast, simple forwarding.

The VFP paper explains the usual answer: this policy is too complex to
implement economically in core routers and hardware, so it runs in the virtual switch on the hosts, which
scales well with the number of servers and leaves the physical network simple ([Firestone, §1](https://www.usenix.org/conference/nsdi17/technical-sessions/presentation/firestone)).

**What it buys us, and the trade-off.** The VFP paper says this policy often cannot economically be implemented at scale in traditional core routers and hardware, so Azure implements it in software on the VM hosts, which scales with the number of servers and lets the physical network stay simple, scalable and fast. The paper describes two responses to the cost of software processing: extensive flow caching, and an offload model for programmable network cards (Parts 2, 4 and 5).

**How.** Each host's virtual switch sits between its VMs and the physical network interface. For a packet
leaving a VM it decides, in order, everything your VPC's objects say: is this source allowed on this interface,
does a security rule allow the flow, which route matches, does an address need translating, and which host
holds the destination.

Then it wraps the packet for the physical network. The receiving host's switch unwraps
it, checks the inbound rules and hands it to the VM. Neither VM sees the physical network, and the physical
network sees only host-to-host packets.

```mermaid
flowchart TD
  C["controllers<br/>(the provider's control plane)"] --> HA["host A: virtual switch"]
  C --> HB["host B: virtual switch"]
  VA["VM 10.1.0.4"] --> HA
  HA -->|"outer header: host A to host B"| F["physical network<br/>knows host addresses only"]
  F --> HB
  HB --> VB["VM 10.1.0.5"]
```

```show
title: "Policy at the edge, a simple core"
text: "Simulated: a packet between two VMs of one VPC on different hosts, and what each box needs to know."
simplifies: "The physical network is one switch; each host's policy is one step; the controllers aren't drawn."
stage:
  nodes:
    vma: {at: [80, 260], kind: host, label: "VM 10.1.0.4"}
    ha: {at: [300, 120], kind: switch, label: "host A virtual switch"}
    core: {at: [520, 40], kind: switch, label: "physical network"}
    hb: {at: [740, 120], kind: switch, label: "host B virtual switch"}
    vmb: {at: [960, 260], kind: host, label: "VM 10.1.0.5"}
  links: [vma-ha, ha-core, core-hb, hb-vmb]
tables:
  "who knows what":
    columns: [box, knows]
    rows: []
simulate:
  - caption: "The VM sends a packet with destination 10.1.0.5. Host A's switch checks the outbound rules and the route, and looks up which host holds 10.1.0.5."
    send: [{from: vma, to: ha, label: "dst 10.1.0.5", color: "#e8590c"}]
    tables: {"who knows what": {set: [["host A", "VPC rules, routes, where 10.1.0.5 is"]]}}
  - caption: "Host A wraps the packet in an outer header addressed to host B. The physical network forwards it on host addresses alone."
    send: [{path: [ha, core, hb], label: "outer dst: host B", color: "#e8590c"}]
    tables: {"who knows what": {set: [["physical network", "host addresses only"]]}}
  - caption: "Host B unwraps it, checks the inbound rules for 10.1.0.5 and delivers it. In the end every customer rule ran on the two hosts, and the core held none."
    send: [{from: hb, to: vmb, label: "dst 10.1.0.5", color: "#e8590c"}]
    tables: {"who knows what": {set: [["host B", "VPC rules for its own VMs"]]}}
```

**Predict.** Two customers both use `10.1.0.0/16`, and each has a VM at `10.1.0.4` on the same host. How can the
host's virtual switch keep their packets apart, when the physical network can't?

<details class="deeper"><summary>Answer</summary>

The switch knows which virtual network each VM interface belongs to, because the controller told it when the VM
was attached. It applies that network's rules and mappings, and the outer header it adds identifies the host,
not the customer address, so the physical network never has to tell the two `10.1.0.4`s apart. Part 3 shows the
lookup.

</details>

```quiz
question: "Why do clouds run VPC policy in a virtual switch on each host rather than in the core routers?"
choices:
  - text: "The policy is per customer and per VM and too complex for core hardware; on the hosts it grows with the number of servers"
    correct: true
    why: "The VFP paper gives that reason: host software scales with the servers and keeps the physical network simple and fast."
  - text: "Core routers can't forward IP packets between hosts"
    why: "They forward host-to-host packets all the time; what they don't hold is every customer's routes and filters."
  - text: "So that each customer can log in to the virtual switch"
    why: "Customers never reach the switch; they change it only through the provider's API."
```

## Part 2 — Azure's VFP: layers, rules and a flow cache

**Why.** Many teams at a provider each own one feature: virtual networks, load balancing, firewalls, billing. If
they all wrote into one rule table they would trip over each other. And looking up dozens of rules for every
packet costs central processing unit (CPU) time on a host that is meant to run customers' VMs.

**Why this design, and what it buys us.** The VFP paper's first goal is to support independent controllers while minimizing dependencies between them, so the load-balancer controller, the firewall controller and the virtual network controller can each program their own layer. Its predecessor was a chain of separate fixed drivers, one per function, which the team judged would not scale (see the fold below).

Packets traverse layers in the opposite order inbound than outbound, so a layer that rewrites addresses, such as the load-balancing network address translation (NAT) layer, forms a boundary: layers above it see one address space and layers below it see another.

Composing the results for the first packet into a single cached header transposition (one combined change to the packet's headers) makes forwarding on later packets independent of the number of layers and rules, and gives an exact-match table simple enough to offload to hardware.

<details class="deeper"><summary>Going deeper: how VFP came about</summary>

Azure's first virtual switch was a chain of separate drivers on Hyper-V: one for the stateful firewall, one for virtual network tunnels, one for load-balancing NAT, one for quality of service. In 2011 the team concluded that writing a new fixed driver for every host function would be neither scalable nor desirable, and started VFP as a single programmable platform instead.

The first release, in 2012, did not scale well once host SDN took off and controllers created many layers: each layer's rules reparsed the packet and rules were matched linearly. A major update in 2013 and 2014, VFPv2, was mostly about serviceability, meaning updates without reboots or interrupting VM connectivity, and about performance ([Firestone, 2017, §2, §2.2 and §6.1](https://www.usenix.org/conference/nsdi17/technical-sessions/presentation/firestone)).

</details>

<details class="deeper"><summary>Going deeper: lazy reconciliation and the generation number</summary>

The paper's requirement is transparency to controllers: if a controller changes rules in a layer, the new rules apply to subsequent packets even if a cached flow exists.

VFP tags
every cached flow with the port's current generation number and increments that number whenever policy changes.
Existing flows are checked *lazily*: only when a packet actually arrives for a flow whose generation number is
older than the port's current generation does VFP re-evaluate the layers and update the cached header
transposition if the result changed ([Firestone, §6.3](https://www.usenix.org/conference/nsdi17/technical-sessions/presentation/firestone)).

If a firewall rule is tightened mid-connection, the next packet that matches the cached entry triggers re-evaluation.

</details>

**How.** The VFP paper describes three ideas (Firestone, §5 and §6):

- **Layers.** VFP is a forwarding extension to Hyper-V's extensible switch. Each VM port's policy is a stack of
  **layers**, each a match-action table owned by one controller. A packet passes the layers one by one, and in
  each the highest-priority matching rule acts on it. Outbound packets cross the layers in one order and inbound
  packets in the opposite order, so a layer that translates addresses on the way out translates them back on
  the way in.
- **Azure's example stack.** From the VM down: a **metering** layer for billing, next to the VM so it counts
  traffic as the VM sees it; an **ACL** (access control list) layer, a stateful firewall; the **load balancer NAT** layer (Ananta),
  between virtual and direct addresses; and the **virtual network** layer, which encapsulates outbound and decapsulates
  inbound, the boundary between customer and provider addresses.
- **The unified flow table.** The first packet of a connection takes the slow path through every layer. VFP
  composes what each layer did into one combined header change (a *header transposition*, such as NAT plus
  encapsulation) and caches it per connection in the **unified flow table**. Later packets of that connection
  match the cache and get the change at once, however many layers and rules there are.

The cache is also what made hardware offload possible: the paper reports that each cached flow is an exact
match, so the cache fits a hash table on a network card. Azure used custom FPGA-based hardware (field
programmable gate arrays) to offload these flows on its newer servers (§9.3, §10.2).

```show
title: "One connection through VFP's layers, then the cache"
text: "Simulated: the first and second outbound packets of one TCP connection on an Azure host, per the VFP paper's example layers."
simplifies: "Four layers with one matching rule each; the inbound path, which crosses the layers the other way, isn't shown."
stage:
  nodes:
    vm: {at: [60, 160], kind: host, label: "VM port"}
    meter: {at: [260, 40], kind: switch, label: "metering layer"}
    acl: {at: [460, 40], kind: switch, label: "ACL layer (stateful)"}
    nat: {at: [660, 40], kind: switch, label: "load balancer NAT layer"}
    vnet: {at: [860, 40], kind: switch, label: "virtual network layer"}
    uft: {at: [460, 280], kind: server, label: "unified flow table"}
    nic: {at: [960, 280], kind: switch, label: "physical NIC"}
  links: [vm-meter, meter-acl, acl-nat, nat-vnet, vnet-nic, vm-uft, uft-nic]
tables:
  "unified flow table":
    columns: [connection, cached action]
    rows: []
simulate:
  - caption: "The first packet of a new TCP connection finds nothing in the unified flow table, so it takes the slow path through every layer."
    send: [{path: [vm, meter, acl, nat, vnet], label: "first packet", color: "#e8590c"}]
  - caption: "The virtual network layer encapsulates it for the destination's host and it leaves through the physical network interface card (NIC)."
    send: [{from: vnet, to: nic, label: "encapsulated", color: "#e8590c"}]
  - caption: "VFP stores the combined result of the layers, count, allow, translate, encapsulate, as one action for this connection."
    tables: {"unified flow table": {set: [["this TCP connection", "meter + NAT + encap"]]}}
  - caption: "The second packet matches the cache and gets the whole action in one step, without visiting a layer. In the end only the first packet paid for the rule lookups."
    send: [{path: [vm, uft, nic], label: "second packet", color: "#e8590c"}]
```

**Predict.** A security team adds a rule to the ACL layer that blocks a connection already in the unified flow
table. Would the cached action keep letting its packets through? What must VFP do?

<details class="deeper"><summary>Answer</summary>

Not for long. The paper's answer is a generation number per port (§6.3): every cached flow is tagged with the
port's generation when it is created, and any policy change increments it. When a packet matches a cached flow
with an older generation, VFP runs it through the current rules again and replaces the cached action if it
changed, so the new block takes effect on the connection's next packet. It is the same trick as the generation
number in a `cloudsync` node document.

</details>

```quiz
question: "In VFP, why does an outbound packet cross the layers in the opposite order to an inbound one?"
choices:
  - text: "So a layer that changes addresses on the way out can undo the change on the way in, and layers above it always see the same address space"
    correct: true
    why: "The paper's example is the load balancer NAT layer: above it is the direct-address space, below it the virtual-address space, in both directions."
  - text: "Because inbound packets are always processed in hardware"
    why: "Direction decides the order of layers, not whether hardware or software handles the packet."
  - text: "To make inbound packets faster"
    why: "Order doesn't change speed; the unified flow table is what makes later packets fast."
```

## Part 3 — Encapsulation and the mapping service

**Why.** A VM in your VPC sends a packet with destination `10.1.0.5`. That is a customer address; the physical
network can't route it, and another customer may use the same address. The sending host needs to know which
physical host holds that VM in this VPC, and the answer changes whenever a VM starts, stops or moves.

**Why this design, and consequences.** The VFP paper says [Open vSwitch](https://www.openvswitch.org/), another virtual switch, has no directory system for looking up the mapping from a customer address to a physical address, that all exception packets go back to the central controller, and that in Open vSwitch the tunnel endpoints on all hosts are expected to be updated whenever a mapping changes.

It calls that acceptable for up to about 1,000 hosts and unusable at Azure's scale.

Encapsulation also adds outer header bytes to every packet, shrinking the effective Maximum Transmission Unit (MTU) unless the underlying fabric carries larger frames.

**How.** In VFP's virtual network layer, an outbound packet's customer address is looked up in a table of customer-to-
provider address mappings, a *resource* the layer's rules refer to. The mappings come from a directory system
(the VL2-style design the paper cites), not from the controller that writes the layer's rules.

When a lookup
misses, VFP raises an event, and a client of VFP's programming interface, such as an agent on the host, can register a callback to handle the miss ([Firestone, §5.5.1](https://www.usenix.org/conference/nsdi17/technical-sessions/presentation/firestone)).
The paper calls such agents part of a distributed controller application rather than part of the data plane
(§10.2).

With the provider address found, the host encapsulates: the original packet, customer addresses intact,
becomes the payload of an outer packet from its own provider address to the destination host's. The paper
discusses network cards that parse VXLAN and another tunnel format and offload their checksums and
segmentation (§9.1).

The general shape, whatever the format:

```mermaid
block-beta
  columns 3
  O["outer IP: host A to host B<br/>(provider addresses)"]:3
  T["tunnel header: which virtual network"]:3
  I["inner IP: 10.1.0.4 to 10.1.0.5<br/>(customer addresses)"]:2
  P["payload"]:1
```

Andromeda's paper names the same split from the controller side: its API to virtual networks hides "the
encapsulation format" from the layers above it ([Dalton, §3](https://www.usenix.org/conference/nsdi18/presentation/dalton)). That is a clue to what providers publish: the
mapping and the wrapping exist everywhere, and their exact formats are an internal detail.

```show
title: "From customer address to provider address"
text: "Simulated: host A's first packet toward a customer address it has no mapping for yet, in the shape the VFP paper describes."
simplifies: "The directory is one box and answers at once; host addresses are written as names, not real provider addresses."
stage:
  nodes:
    vma: {at: [80, 260], kind: host, label: "VM 10.1.0.4"}
    ha: {at: [330, 260], kind: switch, label: "host A"}
    dir: {at: [330, 40], kind: server, label: "directory (mappings)"}
    hb: {at: [700, 260], kind: switch, label: "host B"}
    vmb: {at: [940, 260], kind: host, label: "VM 10.1.0.5"}
  links: [vma-ha, ha-dir, ha-hb, hb-vmb]
tables:
  "host A mappings":
    columns: [customer address, host]
    rows: []
simulate:
  - caption: "The VM sends to 10.1.0.5. Host A's virtual network layer looks up 10.1.0.5 in its mapping table and misses."
    send: [{from: vma, to: ha, label: "dst 10.1.0.5", color: "#e8590c"}]
  - caption: "The miss raises an event; the host's agent asks the directory where 10.1.0.5 lives in this virtual network."
    send: [{from: ha, to: dir, label: "where is 10.1.0.5?", color: "#1c7ed6"}, {from: dir, to: ha, label: "host B", color: "#1c7ed6", at: 0.7}]
    tables: {"host A mappings": {set: [["10.1.0.5", "host B"]]}}
  - caption: "Host A encapsulates the packet: outer source host A, outer destination host B, the customer packet inside, unchanged."
    send: [{from: ha, to: hb, label: "outer: A to B", color: "#e8590c"}]
  - caption: "Host B decapsulates and delivers. In the end the next packets to 10.1.0.5 use the stored mapping, until the VM moves and the mapping changes."
    send: [{from: hb, to: vmb, label: "dst 10.1.0.5", color: "#e8590c"}]
```

**Predict.** The VM at `10.1.0.5` moves from host B to host C. What goes wrong for host A until its mapping
changes, and why must the mapping service learn about the move quickly?

<details class="deeper"><summary>Answer</summary>

Host A keeps encapsulating to host B, which no longer has the VM, so those packets are lost or must be sent on.
The mapping is the only thing tying a customer address to a host, so every move has to update it. Andromeda's
paper describes exactly this during live migration: the old host forwards packets for the moved VM to the new
one until the other hosts are updated (Part 4).

</details>

```quiz
question: "Why can two customers use the same customer address, 10.1.0.4, in the same data center?"
choices:
  - text: "The physical network forwards on provider addresses in the outer header, and each host keeps each virtual network's mappings apart"
    correct: true
    why: "Customer addresses only appear inside the encapsulation and in per-network tables on the hosts."
  - text: "Each customer gets a separate physical network"
    why: "They share the physical network; encapsulation is what lets them share it."
  - text: "The provider translates one of them to a public address"
    why: "No translation is needed between VMs of one VPC; the mapping and the outer header keep them apart."
```

## Part 4 — Google's Andromeda: programming hosts at scale

**Why.** A controller that installs every VM-to-VM route on every host does work that grows with the square of
the network's size, and most of those routes are never used. A controller that waits for the first packet of
each flow adds delay and can be flooded. Andromeda's paper is about finding a model between the two
([Dalton, §3.3](https://www.usenix.org/conference/nsdi18/presentation/dalton)).

**Why this design, and what it buys us.** The Andromeda paper says control plane overhead scales quadratically with network size when every pair is preprogrammed, and that any change in virtual network topology requires propagating state to every node. On the on-demand model the first packet of a flow goes to the controller, which exposes the control plane to accidental or malicious packet floods from VMs. (The four models are defined under How, below.)

Gateways avoid both but need to be provisioned for peak bandwidth, which can vary widely from the average. Hoverboard rests on a measurement: in one production cluster, 84% of VM pairs never communicate and 98% of flows have peak throughput under 20 kbps, and flow bandwidth follows a power law distribution.

By letting shared Hoverboard gateways carry the small flows and programming direct host-to-host routes only for the few large flows, Andromeda combines the scalability of gateways with the latency and throughput of direct paths.

The paper notes that stateful features, such as firewall connection tracking or sticky load balancing, are more challenging to support through Hoverboards.

An earlier Google network that let hosts ask on demand whenever its control plane fell behind had an outage because of it (see the fold below).

<details class="deeper"><summary>Going deeper: what came before Andromeda's model</summary>

Google's virtual network before Andromeda programmed routes in advance but also let hosts ask on demand. When the control plane fell behind, every host started asking, which loaded it further and led to an outage. Andromeda initially used the preprogrammed model exclusively; as networks grew, that model's quadratic scaling kept making provisioning hard, and the team later introduced Hoverboards ([Dalton et al., 2018, §6.3](https://www.usenix.org/conference/nsdi18/presentation/dalton)).

</details>

**How.** The paper describes:

- **A hierarchy of controllers.** A fabric management layer takes the user's intent (networks, subnets, routes,
  firewall rules). VM controllers program each host's virtual switch, based on Open vSwitch, through proxies with
  OpenFlow and proprietary extensions. When a host's switch connects, its VM controller reads the switch's
  state, compares it with what it should be and sends only the updates that resolve the differences (§3.1): a
  reconciler, as `cloudsync` and its agents are in the labs.
- **Four ways to program hosts.**
  - *Preprogrammed*: a full mesh of rules, predictable but quadratic.
  - *On demand*: the first packet of a flow goes to the controller, which is slow for that packet and exposed to
    floods.
  - *Gateway*: packets of some kinds go to gateways, which must be sized for peak traffic.
  - *Hoverboard*, Andromeda's choice: a host sends packets it has no route for to **Hoverboard** gateways, which
    know every virtual network; when a flow's usage crosses a threshold, the controller programs a direct
    host-to-host route for it.
- **Why it works.** In one production cluster, measured over 30 minutes, 84% of VM pairs never communicated, and
  98% of flows peaked below 20 kbit/s; with that threshold, the paper reports a 50-fold gain in control-plane
  scalability (§5.3).
- **Paths on the host.** A *Fast Path* with a per-packet CPU budget of 300 ns handles performance-critical
  flows; heavier per-packet work runs on *coprocessor* threads, so features can grow without slowing the Fast
  Path (§2.2).
- **Live migration.** The VM pauses for a blackout with a median of 65 ms (99th percentile 388 ms); meanwhile
  the old host forwards ("hairpins") packets for the VM to the new one, until other hosts and Hoverboards are
  updated (§3.4).

```show
title: "Andromeda's Hoverboard model"
text: "Simulated: a flow between two VMs on different hosts, first through a Hoverboard gateway, then offloaded to a direct route."
simplifies: "One Hoverboard and one controller; usage reports and the offload threshold are one step each."
stage:
  nodes:
    vm1: {at: [60, 260], kind: host, label: "VM 1"}
    ha: {at: [280, 260], kind: switch, label: "host A switch"}
    hov: {at: [520, 80], kind: router, label: "Hoverboard gateway"}
    ctl: {at: [280, 40], kind: server, label: "VM controller"}
    hb: {at: [760, 260], kind: switch, label: "host B switch"}
    vm2: {at: [960, 260], kind: host, label: "VM 2"}
  links: [vm1-ha, ha-hov, hov-hb, ha-hb, hb-vm2, ctl-ha]
tables:
  "host A flows":
    columns: [destination, sent to]
    rows:
      - ["no route", "Hoverboard"]
simulate:
  - caption: "Host A has no route for VM 2, so it sends the packets to a Hoverboard, which knows every virtual network and forwards them to host B."
    send: [{path: [vm1, ha, hov, hb, vm2], label: "small flow", color: "#e8590c"}]
  - caption: "Host A reports its flows' usage to the controller. This flow has grown past the threshold."
    send: [{from: ha, to: ctl, label: "usage report", color: "#1c7ed6"}]
  - caption: "The controller programs an offload flow on host A: a direct route to host B for VM 2."
    send: [{from: ctl, to: ha, label: "direct route", color: "#2b8a3e"}]
    tables: {"host A flows": {set: [["VM 2", "host B, direct"]]}}
  - caption: "Now the flow goes host to host and bypasses the Hoverboard. In the end the few busy flows get direct routes and the many idle ones cost the hosts nothing."
    send: [{path: [vm1, ha, hb, vm2], label: "busy flow", color: "#e8590c"}]
```

**Predict.** Why does the controller trust usage reports from the sending hosts, not from the Hoverboards, to
decide which flows to offload?

<details class="deeper"><summary>Answer</summary>

An overloaded Hoverboard is exactly the case where offloading matters, and an overloaded gateway may not manage
to send reports. The paper gives that reason for relying on the sending hosts (§3.3.1).

</details>

```quiz
question: "What problem does Andromeda's Hoverboard model solve compared with preprogramming every route?"
choices:
  - text: "Programming every VM pair on every host grows with the square of the network, while most pairs never talk"
    correct: true
    why: "Hoverboards carry the long tail of idle and small flows, so the controller only programs the busy ones on hosts."
  - text: "Preprogrammed routes are slower to forward packets"
    why: "The paper calls the preprogrammed model predictable in performance; its cost is control-plane work and state."
  - text: "Hoverboards are needed to encrypt traffic between hosts"
    why: "Hoverboards do virtual network routing for flows with no direct route; encryption isn't their role in the paper."
```

## Part 5 — AWS Nitro, as far as AWS says

**Why.** AWS hasn't published a paper like VFP or Andromeda about its VPC data plane. What it has published is a
whitepaper on the security design of the **Nitro System**, the hardware and software under AWS's
virtual machines, which AWS calls instances. It answers where VPC networking runs, not how.

**What it buys us, and why this design.** AWS says that in early generation instances of Elastic Compute Cloud (EC2), its virtual machine service, device models and management software ran in a special Amazon Linux VM acting as dom0 on the host CPUs. AWS says moving I/O virtualization to dedicated hardware gives improved performance and stronger security through isolation, and that the small Nitro Hypervisor is a security benefit compared with conventional hypervisors.

The Nitro Hypervisor receives VM management commands from the Nitro Controller, partitions memory and CPU, and assigns virtual functions provided by the Nitro hardware to VMs; it has no networking stack, no general-purpose file system implementations and no peripheral device driver support, and neither a shell nor any type of interactive access mode.

AWS says Nitro runs nearly all the functionality of the virtualization system on the Nitro Cards rather than the main-board CPUs, which gives effectively bare metal performance (AWS, *The Security Design of the AWS Nitro System*).

The trade-off for customers is opacity: the virtual network implementation inside the card is not visible to you.

**How.** From AWS's whitepaper ([*The components of the Nitro System*](https://docs.aws.amazon.com/whitepapers/latest/security-design-of-aws-nitro-system/the-components-of-the-nitro-system.html)):

- **Three parts.** Purpose-built **Nitro Cards**, the **Nitro Security Chip** and the **Nitro Hypervisor**.
- **The cards do the I/O.** Nitro Cards provide all I/O interfaces, including the ones for software-defined
  networking, on hardware physically separate from the main board that runs instances. A **Nitro Card for VPC**
  is one of them.
- **The instance talks to the card directly.** Each card function is divided into virtual functions with
  single-root I/O virtualization (SR-IOV), and the hypervisor assigns them to instances; the network interface
  an instance sees is the Elastic Network Adapter (ENA). The Nitro Hypervisor itself has **no networking
  stack** and no access to the network.
- **The control plane reaches the server through one card.** The Nitro Controller is the only gateway between
  the server and the control planes for instances, their block storage and Amazon VPC.
- **Encryption.** Recent Nitro Cards for VPC encrypt VPC traffic to other instances on hosts with compatible
  cards, with AES-256-GCM, for supported instance types in the same region and the same or peered VPCs, and not
  through a load balancer or transit gateway.

What the whitepaper doesn't describe: the encapsulation format between hosts, how the card learns which host
holds a VPC address, or how security groups and route tables are represented on the card. Those are the parts
VFP and Andromeda published and AWS hasn't, in the pages cited here.

```show
title: "Where an EC2 instance's packets go on a Nitro host"
text: "Simulated: the path the Nitro whitepaper describes, from an instance to the network, and who sets it up."
simplifies: "One card stands for the Nitro Controller and the Nitro Card for VPC; what the card does to the packet isn't published, so it is one step."
stage:
  nodes:
    cp: {at: [520, 40], kind: cloud, label: "EC2 control plane"}
    hv: {at: [160, 40], kind: server, label: "Nitro Hypervisor"}
    inst: {at: [160, 260], kind: host, label: "instance (ENA)"}
    card: {at: [520, 260], kind: switch, label: "Nitro Card for VPC"}
    net: {at: [880, 260], kind: cloud, label: "the data center"}
  links: [cp-card, hv-inst, inst-card, card-net]
simulate:
  - caption: "The EC2 control plane talks to the server only through its Nitro Controller, never to the main board."
    send: [{from: cp, to: card, label: "management API", color: "#1c7ed6"}]
  - caption: "The Nitro Hypervisor gives the instance an SR-IOV virtual function of the card: the ENA the instance sees. The hypervisor has no networking stack."
    send: [{from: hv, to: inst, label: "assigns ENA", color: "#1c7ed6"}]
  - caption: "The instance's packets go straight to the Nitro Card for VPC; the hypervisor isn't on the path."
    send: [{from: inst, to: card, label: "packet", color: "#e8590c"}]
  - caption: "The card sends it on, encrypted when both hosts' cards support it. In the end AWS says where VPC networking runs, but not how the card encapsulates or finds the destination host."
    send: [{from: card, to: net, label: "to the other host", color: "#e8590c"}]
```

**Predict.** A tool inside your instance captures on `eth0`. Will it ever see the encapsulated packets between
hosts, or the card's encryption?

<details class="deeper"><summary>Answer</summary>

No. The instance's interface is the card's virtual function; whatever the card adds or encrypts happens after
the packet leaves the instance and is removed before one arrives. You see customer addresses only, as in
every cloud.

</details>

```quiz
question: "What does AWS's Nitro whitepaper tell you about VPC networking?"
choices:
  - text: "Where it runs: on Nitro Cards, separate from the main board, with the instance using an SR-IOV function of the card"
    correct: true
    why: "The whitepaper places networking on the cards and keeps the hypervisor out of it; it doesn't describe the encapsulation or the mapping."
  - text: "The encapsulation format between hosts"
    why: "The whitepaper cited here doesn't describe it."
  - text: "That the hypervisor's virtual switch filters each packet"
    why: "The whitepaper says the Nitro Hypervisor has no networking stack."
```

## Part 6 — What providers don't publish, and what the labs stand in for

**Why.** When a lab shows a packet dropped by a security group, it is Linux on the VPC router that drops it. You
should know which part of that is the same idea as the real thing and which part is a stand-in, so you don't
carry the wrong lesson to a real cloud.

**How.** The three sources side by side:

| | Azure VFP (2017 paper) | Google Andromeda (2018 paper) | AWS Nitro (whitepaper) |
|---|---|---|---|
| where the virtual switch runs | Hyper-V host, as a switch extension | user-space dataplane on the host, Open vSwitch for control | Nitro Cards, off the main board |
| how policy is programmed | layers of match-action tables, one or more per controller | controller hierarchy, OpenFlow and extensions, reconciled on connect | not described |
| mapping of VM to host | directory system, looked up on a miss | controllers, with Hoverboards for flows without a direct route | not described |
| encapsulation | virtual network layer; VXLAN among the formats discussed for offloads | hidden behind the API | not described |
| what makes it fast | unified flow table; offload to FPGA-based cards | Fast Path with a 300 ns budget; coprocessor threads | dedicated cards; SR-IOV |

What none of these sources gives: today's versions (the papers describe their systems as of 2017 and 2018),
timings you could plan around, quotas inside the switch, and how a change in the API reaches every host in
order. Treat them as how the idea works, not as the provider's current specification.

What the labs use instead:

| Real cloud | In PYITE's labs |
|---|---|
| a virtual switch on every host | one VPC router per VPC (or per zone): routes, `ip rule`s, nftables |
| controllers and the host agents | `cloudsync` on `api` and `pyite-cloudsync-agent` on each node, reconciling every 2 seconds |
| the mapping service | none needed while one router holds the whole VPC; in `overlay-hosts`, EVPN routes over VXLAN play it, as an analogy |
| a flow cache and hardware offload | the Linux kernel's own routing and connection tracking |
| the provider's API | moto |

```show
title: "The same picture, real and in the lab"
text: "Simulated: one change to a VPC, followed through a provider's pieces as the papers describe them, and through the lab's stand-ins."
simplifies: "One host stands for all of them, and the lab's two polling loops are one step each."
stage:
  nodes:
    api: {at: [120, 60], kind: cloud, label: "API"}
    ctl: {at: [480, 60], kind: server, label: "controller"}
    agent: {at: [840, 60], kind: server, label: "host agent"}
    vsw: {at: [840, 260], kind: switch, label: "virtual switch"}
    vm: {at: [480, 260], kind: host, label: "VM"}
  links: [api-ctl, ctl-agent, agent-vsw, vm-vsw]
tables:
  "real against lab":
    columns: [piece, "in the lab"]
    rows: []
simulate:
  - caption: "A change arrives at the provider's API and is stored."
    send: [{from: api, to: ctl, label: "change", color: "#1c7ed6"}]
    tables: {"real against lab": {set: [["API", "moto"]]}}
  - caption: "A controller works out what each affected host must hold, as Andromeda's VM controllers do."
    send: [{from: ctl, to: agent, label: "desired state", color: "#1c7ed6"}]
    tables: {"real against lab": {set: [["controller", "cloudsync"]]}}
  - caption: "The agent on the host programs its virtual switch with the difference."
    send: [{from: agent, to: vsw, label: "program", color: "#2b8a3e"}]
    tables: {"real against lab": {set: [["host agent", "pyite-cloudsync-agent"], ["virtual switch", "the VPC router"]]}}
  - caption: "The VM's next packet meets the new state. In the end the shape is the same in both; the lab's switch is one router you can read with ip and nft."
    send: [{from: vm, to: vsw, label: "packet", color: "#e8590c"}]
```

**Predict.** In the lab, a security group change shows up in `cloudsync.log` a couple of seconds after `tofu
apply`. Can you conclude that a real provider applies the same change on every host in a couple of seconds?

<details class="deeper"><summary>Answer</summary>

No. The lab's delay is its own polling interval. Andromeda's paper reports a median of 184 ms for network
updates in its setup, at that time; AWS and Azure publish no such figure in the sources here. The mechanism
(stored, then pushed to hosts, then in force) carries over; the timing doesn't.

</details>

```quiz
question: "In `overlay-hosts`, EVPN routes over VXLAN tell each host where a VM's address lives. What is that a model of?"
choices:
  - text: "The mapping service, as an analogy: providers do the same job with their own formats, mostly unpublished"
    correct: true
    why: "EVPN gives each host the address-to-host mappings a provider's directory gives its virtual switches; the formats differ."
  - text: "Exactly how AWS VPCs work inside"
    why: "AWS doesn't publish its encapsulation or mapping; the lab labels EVPN as an analogy."
  - text: "The provider's load balancer"
    why: "It answers where an address lives, not how traffic is spread over targets."
```

### Asking the configuration instead

None of these hosts can be inspected from a customer's account: you cannot log in to a Nitro Card or run a
packet capture on a provider's virtual switch to see which rule dropped a packet.

To close that visibility gap,
AWS offers two tools that use **automated reasoning** on a model of your network configuration rather than sending live probe packets across the network.

**Reachability Analyzer** is, in AWS's
words, a configuration analysis tool: you name one source and one destination, and it reports the virtual path hop by hop when the destination is reachable, or the component that blocks it (a security group, network
ACL, route table or load balancer) when it isn't.

**Network Access Analyzer** asks the opposite question across the whole network:
you describe access that shouldn't exist, as a Network Access Scope (any path from the prod VPCs to the dev
VPCs, or from an internet gateway to any interface except the web servers), and it lists every potential path
that matches.

<details class="deeper"><summary>Going deeper: checking a network by its configuration</summary>

Jeff Barr introduced Network Access Analyzer on December 1, 2021, as the alternative to checking network configurations by hand, which he called error prone and hard to scale ([Barr, 2021](https://aws.amazon.com/blogs/aws/new-amazon-vpc-network-access-analyzer/)).

</details>

Because both tools reason over a model of the configuration and send no packets, they add no test traffic to the network; the trade-off is that they show what the rules allow (the view `cloudsync` has in the labs), not whether a host's switch or application daemon is
healthy at that moment.

```quiz
question: "Prod and dev VPCs must never reach each other, and you want to check that across all twenty VPCs at once. Which tool fits?"
choices:
  - text: "Network Access Analyzer, with a scope that matches any path from the prod VPCs to the dev VPCs"
    correct: true
    why: "It searches the whole network for paths that match a scope you call a violation and lists each one it finds."
  - text: "Reachability Analyzer, run once"
    why: "It answers one source and one destination at a time; you would need a run for every pair, and you could still miss one."
  - text: "A ping from one prod VM to one dev VM"
    why: "That tests one pair, at one moment, and only for ICMP; a path on another port or between other VMs stays unseen."
```

## Summary

- A VPC has no router box. It exists as software on every server that runs one of its VMs: the virtual switch on each host
  applies the VPC's routes, filters and translations.
- Policy runs on the hosts because it is too complex to implement economically in core routers. On the hosts it grows with
  the number of servers, and the physical network stays simple and fast.
- Azure's VFP gives each controller its own layer of rules, and caches the combined result of all layers per connection, so
  only a connection's first packet pays for the rule lookups.
- A mapping service says which host holds a customer address. The sending host then wraps the packet in an outer header with
  provider addresses, so customers can reuse the same addresses.
- Andromeda sends small flows through shared Hoverboard gateways and programs direct routes only for busy ones, because
  programming every VM pair grows with the square of the network and most pairs never talk.
- AWS says where VPC networking runs, on Nitro Cards apart from the main board, but not how the cards encapsulate packets or
  find the destination host.
- You can't inspect a provider's hosts. Reachability Analyzer and Network Access Analyzer reason over the configuration
  instead: they show what the rules allow, not whether a host is healthy.
- The labs replace all of this with one VPC router per VPC or zone and a reconciler. The mechanism carries over to a real
  cloud; the timing doesn't.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Host-based SDN | network policy run in software on each server that hosts VMs, programmed by central controllers | Concepts for this lesson |
| Virtual switch | the software on a host that connects its VMs and applies the network policy on the way | Part 1 |
| Layer (VFP) | a match-action table owned by one controller; a packet passes the layers one by one | Part 2 |
| Unified flow table | VFP's cache of one combined action per connection | Part 2 |
| Header transposition | the combined header change that all layers make to a packet, such as NAT plus encapsulation | Part 2 |
| Customer address | the address a VM has inside your VPC; other customers may use the same one | Concepts for this lesson |
| Provider address | the address of the physical host a VM runs on, unique in the data center | Concepts for this lesson |
| Encapsulation | wrapping a packet with customer addresses inside an outer header with provider addresses | Part 3 |
| Mapping service | the lookup that answers which host has a customer address in a given VPC | Part 3 |
| Hoverboard | an Andromeda gateway that knows every virtual network and carries flows with no direct route | Part 4 |
| Nitro Card | AWS hardware, separate from the main board, that provides an instance's I/O, networking included | Part 5 |
| Network Access Analyzer | an AWS tool that lists every potential path matching access you say shouldn't exist | Asking the configuration instead |

## Check your understanding

1. Name the three things a host's virtual switch must know to send a packet from one of your VMs to another VM
   of the same VPC on a different host.

   <details class="deeper"><summary>Answer</summary>

   The VPC's policy for that interface (filters, routes, translation), the host that holds the destination
   customer address (the mapping), and how to encapsulate toward that host's provider address.

   </details>

2. Why does VFP cache one combined action per connection instead of caching each layer's decision?

   <details class="deeper"><summary>Answer</summary>

   One cached action applies everything at once, whatever the number of layers, and an exact-match entry per
   connection is simple enough to offload to a network card.

   </details>

3. What does an Andromeda host do with a packet it has no route for?

   <details class="deeper"><summary>Answer</summary>

   It sends it to a Hoverboard gateway, which knows every virtual network and forwards it; if the flow grows
   past a threshold, the controller programs a direct route on the host.

   </details>

4. Which part of a VPC's data plane does AWS's Nitro whitepaper place on the Nitro Cards, and what does it leave
   undescribed?

   <details class="deeper"><summary>Answer</summary>

   The networking I/O, offered to instances as SR-IOV virtual functions; it doesn't describe the encapsulation,
   the mapping or how VPC rules are represented.

   </details>

```quiz
question: "A colleague says: 'The cloud's router at .1 forwards my packets.' Based on these papers, what is a better picture?"
choices:
  - text: "The virtual switch on the VM's own host makes the routing decision and sends the packet to the destination's host"
    correct: true
    why: "The .1 address is answered by the host's software; there is no separate router box in the path between two VMs."
  - text: "A dedicated router per subnet forwards all its traffic"
    why: "That is the lab's stand-in, one VPC router; the papers describe the decision being made on every host."
  - text: "The physical network routes on the VM's own address"
    why: "The physical network sees only provider addresses in the outer header."
```

## Where you'll see this

- `cloud-design-primer`: the reconciler loop that stands in for a provider's controllers and host agents.
- The `zones` series of this module, above all `overlay-hosts`: one VPC over two hosts, with VXLAN and EVPN as the
  mapping service.
- `platform-cloud-vpc-no-layer2`: the `/32` routes and proxy Address Resolution Protocol (ARP) that stand in for the host answering ARP itself.
- `dc-evpn-vxlan-l2`: the EVPN and VXLAN that `overlay-hosts` builds on.

## Reference

- Daniel Firestone, [*VFP: A Virtual Switch Platform for Host SDN in the Public Cloud*](https://www.usenix.org/conference/nsdi17/technical-sessions/presentation/firestone), NSDI 2017 ([PDF](https://www.usenix.org/system/files/conference/nsdi17/nsdi17-firestone.pdf)): §1 why host SDN, §2 origins and goals, §5 layers, rules and mapping resources, §6 unified flow tables and header transpositions, §9 offloads, §10 lessons
- Michael Dalton et al., [*Andromeda: Performance, Isolation, and Velocity at Scale in Cloud Network Virtualization*](https://www.usenix.org/conference/nsdi18/presentation/dalton), NSDI 2018 ([PDF](https://www.usenix.org/system/files/conference/nsdi18/nsdi18-dalton.pdf)): §2.2 design, §3.1 controllers and reconciliation, §3.3 programming models and Hoverboards, §3.4 live migration, §5.3 flow measurements, §6.3 the outage before Andromeda and the move to Hoverboards
- AWS whitepaper *The Security Design of the AWS Nitro System*, [*The components of the Nitro System*](https://docs.aws.amazon.com/whitepapers/latest/security-design-of-aws-nitro-system/the-components-of-the-nitro-system.html)
- Amazon VPC, [*What is Reachability Analyzer?*](https://docs.aws.amazon.com/vpc/latest/reachability/what-is-reachability-analyzer.html) (configuration analysis, automated reasoning without sending packets, hop-by-hop path, blocking component; Part 6)
- Amazon VPC, [*What is Network Access Analyzer?*](https://docs.aws.amazon.com/vpc/latest/network-access-analyzer/what-is-network-access-analyzer.html) (unintended access, Network Access Scopes with match and exclude paths, prod and dev isolation example; Part 6)
- PYITE's `cloudsync` and `pyite-cloudsync-agent`: `images/auto/cloudsync/` in the PYITE repository
- Jeff Barr, [*New – Amazon VPC Network Access Analyzer*](https://aws.amazon.com/blogs/aws/new-amazon-vpc-network-access-analyzer/), AWS News Blog, December 1, 2021 (Part 6)
