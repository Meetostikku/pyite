# OpenShift networking

## Introduction

**What it is.** Red Hat OpenShift is Kubernetes with the batteries installed and the doors locked. Upstream Kubernetes, which you build in `platform-kubernetes`, hands you an empty socket for Internet Protocol (IP) networking: you choose a Container Network Interface (CNI) plugin, an ingress controller, a Domain Name System (DNS) setup and a firewall story yourself.

OpenShift ships one opinionated answer for each, managed by operators that keep putting it back the way Red Hat designed it. This reading walks through that answer: the OVN-Kubernetes network under every pod (built on Open Virtual Network, OVN), the Route object that publishes applications, the egress features that give a namespace a predictable source address, and a list of the places where an upstream Kubernetes habit will surprise you.

**Where it came from.** Some of OpenShift's choices came before upstream Kubernetes had one. Red Hat's own account is that it needed a way to let users outside the cluster reach a Service before Kubernetes had one, built the Route for it, and then contributed the design principles behind it to the community, where they influenced Ingress ([Red Hat blog, 2018](https://www.redhat.com/en/blog/kubernetes-ingress-vs-openshift-route)). A Route could already split traffic between several backends and keep a client on one pod, and Red Hat kept it when the standard arrived; since OpenShift 3.10 an Ingress is accepted and turned into Routes.

**Where this lesson fits.** No PYITE lab runs OpenShift. Even its smallest documented form, single-node OpenShift, needs at least 8 virtual CPUs (vCPUs), 16 GB of memory and 120 GB of storage for that one node, by Red Hat's 4.19 requirements, and more if operators are added at install time; PYITE's labs run in one small virtual machine (VM) that they share.

Everything here is drawn from Red Hat's OpenShift Container Platform 4 documentation and the upstream OVN-Kubernetes project. The commands are real, but their output is described in general terms rather than pasted; the one real capture, in "Seen in a running lab", comes from a PYITE Kubernetes lab, not from OpenShift.

OVN-Kubernetes itself you can run: `k8sops-ovn-kubernetes` puts upstream OVN-Kubernetes 1.4 on a two-node k3s cluster and reads, from live output, the logical network, a Service as a load balancer, a packet traced with `ovn-trace` and the same packet in Geneve on the wire, with its MTU.

This is the seventh lesson of the packet walk and troubleshooting module, after `k8sops-clustermesh`, and `k8sops-ovn-kubernetes` closes the module.

## Before you start

- Kubernetes networking on an upstream cluster (required): pods, Services, kube-proxy, Ingress and NetworkPolicy, as the Kubernetes series in the basics module teaches them. Every section below compares OpenShift with that baseline.
- Linux namespaces, veth pairs, bridges and NAT (required), from the lab on namespaces, veth and bridges: the parts that OVN-Kubernetes puts together for you.
- VXLAN overlays (recommended): why a tunnel hides pod addresses from the network under it, and what its headers cost.
- The Transport Layer Security (TLS) handshake in outline (recommended): the section on Routes depends on what a router can read before anything is decrypted.

## Concepts for this lesson

A few building blocks carry the whole lesson. Each one has a Linux cousin you've already met.

- **Open vSwitch (OVS)** is a software switch that runs in the Linux kernel's datapath with a user-space daemon (`ovs-vswitchd`) programming it. Where the Linux bridge from `hostnet-linux-namespaces` learns Media Access Control (MAC) addresses and floods, an OVS bridge forwards by **flow rules**: "a packet matching these header fields gets these actions". The rules are written in the OpenFlow language, and you list them with `ovs-ofctl dump-flows`.
- **Open Virtual Network (OVN)** sits on top of OVS. You describe a *logical* network (switches, routers, load balancers, access control lists) in a database, and OVN compiles it into OpenFlow rules on every node. Nobody writes flow rules by hand: you say "this logical switch has these ports", and OVN works out the flows.
- **OVN-Kubernetes** is the CNI plugin that translates Kubernetes objects (pods, Services, NetworkPolicies, nodes) into that OVN logical network. It has been OpenShift's default network plugin since 4.12, and the only one since 4.17, when the older OpenShift Software-Defined Networking (SDN) plugin was removed.
- **Geneve** (Generic Network Virtualization Encapsulation, Request for Comments (RFC) 8926) is the tunnel that carries pod traffic between nodes. Like Virtual Extensible LAN (VXLAN) in `dc-reading-vxlan-evpn-l2`, it wraps the pod's frame in an outer User Datagram Protocol (UDP) packet, here with destination port 6081, but it adds room for variable-length options that OVN uses to carry metadata.
- **Operators** are controllers that own a piece of the cluster's configuration. The Cluster Network Operator owns the network plugin, the Ingress Operator owns the routers, and the DNS Operator owns CoreDNS. If you edit something an operator owns, it reverts your edit. You change the operator's configuration object instead.

The analogy that helps most: upstream Kubernetes networking is a kit car, and OpenShift is a factory car with a sealed bonnet. You can still see every part, and the parts are standard, but you service it through the dealer's tools.

The sealed bonnet is a trade, and it helps to say what is traded. A platform that chooses for you can be tested as one combination, upgraded as one unit and supported by one phone call; you give up the choice, and you give up the quick fix by hand.

For a network engineer the second loss is the larger one, because the repair you'd make on a node at three in the morning is exactly what an operator is built to undo. So on this platform the first question isn't only "what is wrong?" but also "who owns this setting?".

## The OVN logical network

> **Run it:** `k8sops-ovn-kubernetes` shows this section's diagram as `ovn-nbctl show` prints it on a real node, and Part 5 there measures the Geneve bytes this lesson adds up.

OVN-Kubernetes draws a logical network diagram for the cluster and stores it in the OVN **northbound database**. A daemon called `ovn-northd` turns that diagram into logical flows in the **southbound database**, and `ovn-controller` on each node turns logical flows into real OpenFlow rules in that node's OVS. Since OpenShift 4.14, OVN-Kubernetes runs in **interconnect mode**: every node is its own OVN "zone" with its own northbound and southbound databases inside the `ovnkube-node` pod, so a database problem stays on one node instead of stalling the cluster.

The logical diagram looks like this. It shows two nodes of a cluster, and the way out of the cluster for node1 only:

```mermaid
flowchart TB
  P1["pod A<br/>10.128.0.5"] --- NS1["node switch<br/>node1 · 10.128.0.0/23"]
  P2["pod B<br/>10.129.0.7"] --- NS2["node switch<br/>node2 · 10.129.0.0/23"]
  NS1 --- CR1["ovn_cluster_router<br/>node1's zone"]
  NS2 --- CR2["ovn_cluster_router<br/>node2's zone"]
  CR1 --- TS["transit switch<br/>(links the zones)"]
  CR2 --- TS
  CR1 --- JS["join switch<br/>node1's zone"]
  JS --- GR1["gateway router<br/>GR_node1"]
  GR1 --- EXT["external switch"]
  EXT --- BREX["br-ex · node1 NIC"]
```

Read it from the pod outward:

- **Node switch.** Each node gets one logical switch and one slice of the cluster network. With the default `clusterNetwork` of `10.128.0.0/14` and a `hostPrefix` of 23, each node owns a `/23`: 510 pod addresses. Every pod's `eth0` is a port on its node's switch.
- **Cluster router.** `ovn_cluster_router` exists on every node: in interconnect mode each node runs its own router of that name for its own zone. The node where a packet starts routes it toward the right node, and that node's router finds the pod, so there is no central box in the path.
- **Transit switch.** In interconnect mode, the cluster routers of different zones meet on a transit switch, which is how node1's router knows that `10.129.0.0/23` lives behind node2.
- **Join switch and gateway router.** Each node has a gateway router (`GR_<node>`) joined to the cluster router through a join switch on an internal subnet (`100.64.0.0/16` by default). The gateway router performs source NAT (SNAT), the Network Address Translation that rewrites the source address, for traffic leaving the cluster and holds the load balancers for NodePort Services.
- **External switch and `br-ex`.** The gateway router reaches the physical network through an external logical switch mapped onto the OVS bridge `br-ex`, which owns the node's real Network Interface Card (NIC) and the node's IP address.

On the node itself there are two OVS bridges. `br-int` (the integration bridge) holds every pod's host-side veth end and the Geneve tunnel ports. `br-ex` holds the physical NIC. You can see both with `ovs-vsctl show` in a debug shell on a node.

One more port on `br-int` matters when you troubleshoot: the **management port**, a Linux interface called `ovn-k8s-mp0`. It is the host's own leg into its node switch, with an address from the node's pod subnet (the upstream gateway-modes example shows `10.244.1.2` in `10.244.1.0/24`). Communication between the host and the pods on it goes through it, and so do the EgressIP reachability probes described below.

<details class="deeper"><summary>Going deeper: what each node's slice of addresses holds, and the internal subnets</summary>

Red Hat's documentation counts a `/23` as 510 pod addresses: 2^(32−23) = 512, less two. A few of those still go to OVN-Kubernetes itself rather than to pods, the management port's address among them, so the real pod count per node is slightly lower.

Two internal ranges never appear on the physical network but do appear in `ovn-nbctl show` and in captures on `br-int`:

- **The join subnet** (`internalJoinSubnet`, default `100.64.0.0/16`) addresses the links between the cluster router and every gateway router.
- **The transit switch subnet** (`internalTransitSwitchSubnet`, default `100.88.0.0/16`, used in interconnect mode) addresses each zone's cluster-router port on the transit switch.

Both come from the shared address space of Request for Comments (RFC) 6598, `100.64.0.0/10`. Red Hat's documentation says neither may overlap any other subnet used by OVN-Kubernetes or on the hosts, and its knowledge base warns that the defaults can conflict with existing infrastructure networks. Since OpenShift 4.17 both can be set at install time (in the network operator's manifest); changing them after installation is also documented.

</details>

```show
title: From diagram to OpenFlow on every node
text: How a pod network created by OVN-Kubernetes becomes forwarding rules.
simplifies: One node's chain is shown; in interconnect mode each node runs its own databases and northd.
stage:
  nodes:
    nb: {at: [100, 80], kind: host, label: northbound DB}
    northd: {at: [400, 80], kind: host, label: ovn-northd}
    sb: {at: [700, 80], kind: host, label: southbound DB}
    ctl: {at: [700, 320], kind: host, label: ovn-controller}
    ovs: {at: [400, 320], kind: switch, label: br-int (OVS)}
  links: [nb-northd, northd-sb, sb-ctl, ctl-ovs]
simulate:
  - caption: A pod starts on node1. OVN-Kubernetes adds a logical switch port for its eth0 to node1's switch in the northbound database.
    send: [{from: nb, to: northd, label: logical port, color: "#1c7ed6"}]
  - caption: ovn-northd compiles the logical diagram into logical flows in the southbound database.
    send: [{from: northd, to: sb, label: logical flows, color: "#1c7ed6"}]
  - caption: ovn-controller on the node turns those into real OpenFlow rules in br-int. Now the pod's packets can be switched and routed.
    send: [{from: sb, to: ctl, label: flows for node1, color: "#1c7ed6"}, {from: ctl, to: ovs, label: OpenFlow rules, color: "#2b8a3e", at: 0.5}]
```

```quiz
question: "With clusterNetwork 10.128.0.0/14 and hostPrefix 23, what does each node get?"
choices:
  - text: "Its own logical switch with a /23 of pod addresses, 510 usable"
    correct: true
    why: "Each node switch owns one slice of the cluster network."
  - text: "A /14 shared with every other node"
    why: "The /14 is the whole cluster; it's cut into /23 per node."
  - text: "A single address per pod from the node's own subnet"
    why: "Pods use the cluster network, not the node subnet."
```

```quiz
question: "Where does routing between pods on different nodes happen?"
choices:
  - text: "On both nodes: the sending node's own router picks the way to the other node, and that node's own router finds the pod"
    correct: true
    why: "In interconnect mode every node runs its own cluster router, and the transit switch links them. No central router box is in the path."
  - text: "On a central gateway router"
    why: "Gateway routers handle traffic leaving the cluster, not pod-to-pod."
  - text: "On the physical network's routers"
    why: "The physical network only sees Geneve between node addresses."
```

## A pod-to-pod packet across nodes

Pod A (`10.128.0.5` on node1) opens a Transmission Control Protocol (TCP) connection with destination address `10.129.0.7`, pod B on node2. Here is what happens, step by step:

```mermaid
sequenceDiagram
  participant A as pod A (node1)
  participant I1 as br-int node1
  participant I2 as br-int node2
  participant B as pod B (node2)
  A->>I1: frame, dst IP 10.129.0.7
  Note over I1: logical switch, router, ACLs<br/>all evaluated as OpenFlow
  I1->>I2: Geneve, UDP 6081, outer dst = node2 IP
  Note over I2: decap, read tunnel metadata<br/>(transit switch ports), then node2's<br/>own router finds pod B's port
  I2->>B: frame, dst MAC = pod B
```

1. The frame leaves pod A's `eth0` and arrives on its veth peer, a port on `br-int`. That port is pod A's logical switch port.
2. OVS runs the pipeline that OVN compiled: logical switch (is the destination on this switch? no), logical router (longest match: `10.129.0.0/23` is behind node2), NetworkPolicy access control lists, and connection tracking. All of it happens in one pass of OpenFlow tables, usually cached in the kernel datapath after the first packet.
3. The packet egresses node1 inside a Geneve tunnel: outer source address node1's IP, outer destination address node2's IP, UDP destination port 6081. A Geneve option carries OVN's metadata, which tells node2 which logical port and datapath the packet belongs to.
4. On node2, `br-int` strips the tunnel, reads the metadata and hands the packet to node2's own cluster router, which finds pod B's port and delivers the inner frame there.

```show
title: Pod A to pod B inside a Geneve tunnel
text: Pod A (10.128.0.5 on node1) sends to pod B (10.129.0.7 on node2).
simplifies: Two nodes and one physical switch; the OpenFlow pipeline is one step.
stage:
  nodes:
    podA: {at: [80, 320], kind: host, label: pod A 10.128.0.5}
    node1: {at: [300, 200], kind: switch, label: node1 br-int}
    phys: {at: [500, 60], kind: switch, label: physical network}
    node2: {at: [700, 200], kind: switch, label: node2 br-int}
    podB: {at: [920, 320], kind: host, label: pod B 10.129.0.7}
  links: [podA-node1, node1-phys, phys-node2, node2-podB]
simulate:
  - caption: The frame leaves pod A's eth0 and arrives on its veth peer, a port on br-int.
    send: [{from: podA, to: node1, label: "dst 10.129.0.7", color: "#e8590c"}]
  - caption: "One pass of OpenFlow: logical switch, then cluster router (10.129.0.0/23 is behind node2), NetworkPolicy ACLs and conntrack."
    ports: {node1:phys: {text: "route → node2", tone: info}}
  - caption: The packet leaves node1 in Geneve, UDP destination port 6081, between the two node addresses. The VNI and an option carry OVN's datapath and port.
    send:
      - path: [node1, phys, node2]
        label: Geneve
        color: "#e8590c"
        pdu: {proto: Geneve (UDP 6081), Outer src: node1 IP, Outer dst: node2 IP, VNI: logical datapath, Option: OVN port metadata, Inner dst: 10.129.0.7}
        tag: [Outer dst, Inner dst]
  - caption: node2's br-int strips the tunnel and reads the metadata. node2's own cluster router then finds pod B's port, and the inner frame is delivered there.
    send: [{from: node2, to: podB, label: "dst 10.129.0.7", color: "#e8590c"}]
```

```figure
type: header
title: Geneve base header as OVN-Kubernetes uses it
note: "Layout from RFC 8926 §3.4."
fields:
  - {name: Version, short: Ver, bits: 2, value: 0, about: "Geneve version, currently 0"}
  - {name: Options Length, short: Opt Len, bits: 6, about: "Length of the options that follow, in 4-byte words"}
  - {name: OAM flag, short: O, bits: 1, about: "Set on control packets for operations and maintenance; 0 for pod traffic"}
  - {name: Critical options flag, short: C, bits: 1, about: "Set if an option must be understood by the receiver"}
  - {name: Reserved, short: Rsvd, bits: 6, about: "Sent as zero"}
  - {name: Protocol Type, bits: 16, value: "0x6558", about: "What the inner payload is; 0x6558 means an Ethernet frame"}
  - {name: Virtual Network Identifier, short: VNI, bits: 24, highlight: true, about: "OVN puts the logical datapath (which switch or router) here"}
  - {name: Reserved, bits: 8, about: "Sent as zero"}
```

**The MTU tax.** Geneve plus its outer headers costs 100 bytes in OpenShift's accounting, so the documented rule is: the cluster network Maximum Transmission Unit (MTU) is the hardware MTU minus 100. On a 1,500-byte network, pods get 1,400. The old OpenShift SDN plugin used VXLAN and subtracted 50.

If someone later lowers the physical MTU without telling OpenShift, small requests work and large responses vanish, exactly the Path MTU Discovery (PMTUD) black hole you know from the TCP module. OpenShift supports changing the cluster MTU as a rolling operation through the Cluster Network Operator; you never edit the interfaces directly.

**Why a tunnel with room to grow.** Geneve describes only the packet and leaves space for typed options, because the needs of future control planes can't be known ([RFC 8926 §2](https://www.rfc-editor.org/rfc/rfc8926.html#section-2)). OVN is a customer of that decision: it needs to send its logical ports with every packet, and it could define an option for them without asking for a new protocol. The price is a header whose length varies, which hardware has to be built to handle, and an MTU rule that must allow for more than today's options.

<details class="deeper"><summary>Going deeper: from VXLAN to Geneve</summary>

VXLAN's specification also prescribed how endpoints should learn about each other, by multicast. Geneve's authors, from Intel and VMware among others, looked at what happened next: people kept VXLAN's packet format and built many different control planes on it. So Geneve says nothing about how endpoints learn ([RFC 8926 §2](https://www.rfc-editor.org/rfc/rfc8926.html#section-2)).

</details>

<details class="deeper"><summary>Going deeper: where the 100 bytes go, and what the tunnel metadata says</summary>

Add up what Geneve wraps around a pod's IPv4 packet, outermost first:

| Layer | Bytes | Why it's there |
|---|---|---|
| Outer IPv4 header | 20 | node1's address to node2's address (40 if the nodes talk IPv6) |
| Outer UDP header | 8 | destination port 6081; RFC 8926 recommends a source port computed from the inner flow, so the physical network's equal-cost multipath (ECMP) can spread flows |
| Geneve base header | 8 | the fields in the figure above |
| OVN's Geneve option | 8 | a 4-byte option header plus 4 bytes of data |
| Inner Ethernet header | 14 | the pod's own frame header, carried whole |
| **Total** | **58** | 78 with an IPv6 underlay |

The same sum for VXLAN, which has a fixed 8-byte header and no options, is 50, the same figure as the old plugin's. Red Hat's 100 is larger than either sum; it leaves room for an IPv6 underlay and longer options, though the documentation states only the rule, not the breakdown.

The metadata is how node2 knows where the packet belongs. Per `ovn-architecture(7)`, OVN puts the **logical datapath identifier** (which logical switch or router the packet is in) in the Geneve Virtual Network Identifier (VNI), and the **logical ingress and egress ports** in a Geneve option with class `0x0102` and type `0x80`. Its 32-bit value holds 1 reserved bit, a 15-bit ingress port and a 16-bit egress port.

node1 has already chosen the egress port on that datapath, so node2 doesn't repeat the choice. In interconnect mode the datapath is the transit switch and the port is the one that leads to node2's own cluster router, which then finds the pod.

</details>

**Services without kube-proxy.** Upstream Kubernetes usually turns a ClusterIP Service into iptables or IP Virtual Server rules with `kube-proxy`. OVN-Kubernetes doesn't run `kube-proxy` at all. Each Service becomes an OVN load balancer attached to the node switches and gateway routers, so the destination address rewrite (ClusterIP to a pod IP) happens in the same OpenFlow pass, on the node where the client pod lives.

`iptables -t nat -L` on an OpenShift node will not show you the per-Service rules it does on a `kube-proxy` cluster; `ovn-nbctl lb-list` in the node's database container will. (OVN-Kubernetes does keep a few host-side rules of its own, for traffic that the node itself sends to Services, but the pod-to-Service translation is all in OVN.)

<details class="deeper"><summary>Going deeper: the first packet, the flow cache and the Service load balancer</summary>

OVS has two layers. `ovs-vswitchd` in user space holds the full OpenFlow tables, one per stage of OVN's logical pipeline. The kernel datapath holds only a table of flows it can match quickly. The OVS datapath documentation describes what happens between them:

1. The kernel looks the packet up in its flow table. If nothing matches, it queues the packet to user space (an *upcall*).
2. `ovs-vswitchd` decides what to do with it from the OpenFlow tables and normally installs a flow in the kernel so that later packets of the same kind are handled there. The flow can be *wildcarded*: a mask marks which header bits must match exactly and which don't matter, so one kernel flow can cover many connections.
3. Later packets match the kernel flow and never leave the kernel. `ovs-dpctl dump-flows` lists the kernel's flows; `ovs-ofctl dump-flows br-int` lists the full OpenFlow tables.

A consequence follows from that design: the first packet of a new kind of traffic costs a trip to user space, so a burst of new connections that don't fit existing kernel flows loads `ovs-vswitchd` more than the same traffic over established connections.

A ClusterIP Service in that pipeline is an OVN load balancer: a virtual IP and port mapped to a list of backend addresses. `ovn-nb(5)` says OVN "statefully" replaces the destination address with one of the backends, so the choice is kept for the rest of the connection, and that backends are chosen through an OpenFlow *select* group, by default with a datapath-computed hash. OVN load balancers also have an `affinity_timeout` option that sends new connections from the same client to the same backend for that many seconds.

</details>

**NetworkPolicy as access control lists.** A NetworkPolicy becomes OVN Access Control List (ACL) entries on the logical switch ports of the selected pods, backed by address sets that OVN-Kubernetes keeps up to date as pods come and go. OpenShift also supports the cluster-scoped AdminNetworkPolicy and BaselineAdminNetworkPolicy objects, which let a cluster administrator write rules that namespace owners cannot override.

```quiz
question: "The physical MTU is 1,500. What MTU do pods get with OVN-Kubernetes?"
choices:
  - text: "1,400, because Geneve and its outer headers cost 100 bytes in OpenShift's accounting"
    correct: true
    why: "Cluster MTU is the hardware MTU minus 100."
  - text: "1,450, as with VXLAN"
    why: "That was the old OpenShift SDN plugin's 50-byte overhead."
  - text: "1,500, because Geneve fragments"
    why: "Tunnels don't fragment pod traffic for you; the MTU is reduced instead."
```

```quiz
question: "How does OVN-Kubernetes implement a ClusterIP Service without kube-proxy?"
choices:
  - text: "As an OVN load balancer, so the address rewrite happens in the same OpenFlow pass"
    correct: true
    why: "Services become load balancers on node switches and gateway routers."
  - text: "With iptables rules written by ovn-controller"
    why: "ovn-controller writes OpenFlow rules, not iptables; the Service rewrite happens in OVS."
  - text: "Through the HAProxy routers"
    why: "Routers publish HTTP Routes; ClusterIP Services are OVN load balancers."
```

## Gateway modes: how traffic leaves a node

Pod traffic with a destination outside the cluster has to leave through some node's physical NIC with a source address the outside world can answer. OVN-Kubernetes has two ways to do it, set by `gatewayConfig.routingViaHost` in the network operator's configuration:

| Mode | Path of a packet leaving the cluster | When you'd pick it |
|---|---|---|
| **Shared gateway** (default) | pod → node switch → cluster router → gateway router (SNAT to the node IP) → `br-ex` → NIC. The host's own routing table and `iptables` are bypassed. | Normal clusters: everything stays in OVS, fast and predictable |
| **Local gateway** (`routingViaHost: true`) | pod → OVN → the node's Linux kernel routing table → NIC. The host's routes and Netfilter rules apply. | You need the node's own routing table (extra routes, policy routing) to steer egress traffic |

The difference matters when you troubleshoot. In shared gateway mode, a static route you add to the node with `ip route add` does nothing for pod traffic, because pod packets never visit the kernel's routing table. That surprises everyone who comes from `hostnet-linux-namespaces`, where every packet eventually met `ip route`.

In local gateway mode the hand-off to the kernel goes through the management port: the cluster router's route for pod traffic points at `ovn-k8s-mp0`, and the host's routing table and iptables or nftables masquerading handle the last hop out. The upstream project recommends this mode when you need custom egress routing, virtual routing and forwarding (VRF) instances or policy routing; shared mode is the one that supports full OVS hardware offload.

The two modes are two answers to the question of who should be in charge of the last hop. Shared mode has fewer moving parts and keeps the packet in one engine from pod to wire, which is why a network card that can run that engine's rules can take over the whole path. Local mode gives the packet back to Linux, with all that Linux can do to it and more rules on the host to keep right ([OVN-Kubernetes, Gateway Modes](https://github.com/ovn-kubernetes/ovn-kubernetes/blob/master/docs/design/gateway-modes.md)).

Neither is a tuning knob to try during an outage. Changing it changes where every outgoing packet's evidence is, so a runbook written for one mode sends you to the wrong tables in the other.

```show
title: Shared gateway bypasses the host's routing table
text: A pod on node1 sends to an outside address, and an admin has added a static route on node1.
simplifies: One node; the gateway router's SNAT is shown as a port chip.
stage:
  nodes:
    pod: {at: [100, 200], kind: host, label: pod}
    ovn: {at: [350, 200], kind: switch, label: "OVN (GR_node1)"}
    host: {at: [600, 60], kind: router, label: node1 kernel routes}
    brex: {at: [600, 340], kind: switch, label: br-ex}
    ext: {at: [900, 200], kind: host, label: outside}
  links: [pod-ovn, ovn-host, ovn-brex, host-ext, brex-ext]
start:
  ports: {host:ovn: {text: "ip route add …", tone: info}}
simulate:
  - caption: "Shared gateway (default): the gateway router SNATs to the node IP and sends the packet straight out br-ex. The kernel's routing table, and the static route, are never consulted."
    send: [{path: [pod, ovn, brex, ext], label: "src node IP", color: "#e8590c"}]
    ports: {ovn:brex: {text: SNAT, tone: info}}
  - caption: "Local gateway (routingViaHost true): the packet is handed to node1's kernel, so its routes and Netfilter rules, including the static route, apply."
    send: [{path: [pod, ovn, host, ext], label: via host routes, color: "#e8590c"}]
```

```quiz
question: "You add a static route on an OpenShift node, but pod traffic ignores it. Why?"
choices:
  - text: "In shared gateway mode, pod packets leave through br-ex and never visit the host's routing table"
    correct: true
    why: "Switch to local gateway (routingViaHost) if pods must follow host routes."
  - text: "Static routes need a reboot to apply"
    why: "They apply at once to traffic that consults the kernel table."
  - text: "Pods can't leave the cluster"
    why: "They can; they just don't use the host's routes in shared mode."
```

## Routes: publishing an application

Before Kubernetes had an Ingress object, OpenShift 3 had **Routes**, and Routes are still the native way to publish a web application on OpenShift. A Route says "requests whose host name is `shop.apps.example.com` go to Service `shop`". The **Ingress Controller**, run by the Ingress Operator, implements Routes with pods called routers, which run the HAProxy load balancer (the default one is `router-default` in the `openshift-ingress` namespace).

The platform has two objects for one job because the Route came first (the Introduction has the story). If you write manifests for several kinds of cluster, the standard object travels better; if you stay on OpenShift, the Route says more.

```mermaid
flowchart LR
  C["client<br/>shop.apps.example.com"] --> DNS["wildcard DNS<br/>*.apps.example.com"]
  DNS --> LB["load balancer or<br/>node ports 80/443"]
  LB --> R["router pod<br/>(HAProxy)"]
  R -->|"Host or SNI match"| EP["pod endpoints<br/>of Service shop"]
```

Three details make Routes work:

- **Wildcard DNS.** The cluster has an apps domain, `*.apps.<cluster>.<base domain>`, and DNS resolves every name under it to the routers' address. A new Route needs no DNS change.
- **Endpoints, not the Service address.** HAProxy reads the Service's endpoints and balances across pod IPs directly, which is why session stickiness (a cookie by default) works.
- **Matching by name.** For plain Hypertext Transfer Protocol (HTTP) the router matches the `Host` header. For TLS it matches the Server Name Indication (SNI) field the client sends in its TLS ClientHello, before any decryption.

Routes have three TLS termination types, and choosing the right one is most of the Route design work:

| Termination | Where TLS ends | Router sees | Use it when |
|---|---|---|---|
| `edge` | at the router | plain HTTP inside | The pod speaks plain HTTP; the router holds the certificate |
| `passthrough` | at the pod | only the SNI name | The pod must hold its own certificate (mutual TLS, end-to-end encryption) |
| `reencrypt` | at the router, then a new TLS session to the pod | plain HTTP between the two sessions | You want the router to inspect or add headers, but still encrypt inside the cluster |

<details class="deeper"><summary>Going deeper: how the router balances, times out and redirects</summary>

A Route's behavior beyond "which pods" is set with annotations and a few fields that HAProxy reads:

- **Balancing.** `haproxy.router.openshift.io/balance` picks the algorithm for one Route: `random`, `roundrobin`, `leastconn` or `source` (a hash of the client address). The router-wide default for passthrough Routes comes from `ROUTER_TCP_BALANCE_SCHEME` (documented as `source`), because the router can't see a cookie inside encrypted traffic; other Routes use `ROUTER_LOAD_BALANCE_ALGORITHM`, which current Red Hat documentation gives as `random`. Releases before 4.8 used `leastconn`, and the change was reverted for a while in 4.8 and 4.9 after `random` raised HAProxy's memory use, so read the value on your own cluster's router deployment before you assume either.
- **Stickiness.** Where the router can see HTTP, it sets a cookie that records which pod served the client, so later requests go back to it. `haproxy.router.openshift.io/disable_cookies: "true"` turns that off, and the balance algorithm then picks a pod for every request.
- **Timeouts.** `haproxy.router.openshift.io/timeout` sets the router's server-side timeout for one Route; without it the router default (`ROUTER_DEFAULT_SERVER_TIMEOUT`, documented as 30 seconds) applies. A long-running request (a report, a large upload) that outlasts it is cut by the router, not by the application, which is a classic "works in testing, fails in production" ticket.
- **Plain HTTP on a TLS Route.** `spec.tls.insecureEdgeTerminationPolicy` is `None` (or empty: plain HTTP refused), `Allow` (serve both) or `Redirect` (send plain HTTP clients to HTTP Secure (HTTPS)).

A passthrough Route can't add anything inside encrypted traffic, so the pod sees the connection arrive from the router and can't learn the client's address from an HTTP header.

</details>

An upstream Ingress object works on OpenShift too: the ingress-to-route controller converts it into a Route behind the scenes. Large clusters run several Ingress Controllers and **shard** Routes between them with label selectors, for example one router for internet-facing Routes and another for internal ones.

OpenShift also supports the Kubernetes Gateway Application Programming Interface (API) for cluster ingress, Generally Available since OpenShift 4.19: the Ingress Operator manages the Gateway API resource definitions (Gateway API 1.2.1 in 4.19), and OpenShift Service Mesh 3, built on Istio and Envoy, provides the implementation. Routes and HAProxy remain the default.

```show
title: The router picks a Route by name, before or after decrypting
text: Two HTTPS requests reach the HAProxy router, one for an edge Route and one for a passthrough Route.
simplifies: One router pod and two backend pods; wildcard DNS already points every apps name at the router.
stage:
  nodes:
    client: {at: [100, 200], kind: host}
    router: {at: [450, 200], kind: switch, label: router-default (HAProxy)}
    shop: {at: [850, 80], kind: host, label: shop pod}
    bank: {at: [850, 320], kind: host, label: bank pod}
  links: [client-router, router-shop, router-bank]
simulate:
  - caption: The ClientHello for shop.apps.example.com carries the name in SNI. The shop Route is edge, so the router ends TLS with its own certificate.
    send:
      - from: client
        to: router
        label: TLS ClientHello
        color: "#1c7ed6"
        pdu: {proto: TLS ClientHello, SNI: shop.apps.example.com}
  - caption: The router sends plain HTTP straight to a shop pod's IP, picked from the Service's endpoints, not its ClusterIP.
    send: [{from: router, to: shop, label: plain HTTP, color: "#e8590c"}]
  - caption: The bank Route is passthrough. The router reads only SNI and forwards the encrypted bytes; the bank pod holds the certificate.
    send:
      - {from: client, to: router, label: "ClientHello · SNI bank…", color: "#1c7ed6"}
      - {from: router, to: bank, label: TLS (untouched), color: "#c2255c", at: 0.4}
```

```quiz
question: "Which Route termination lets the pod keep its own certificate for end-to-end encryption?"
choices:
  - text: "passthrough"
    correct: true
    why: "The router sees only SNI and never decrypts."
  - text: "edge"
    why: "edge ends TLS at the router and sends plain HTTP to the pod."
  - text: "reencrypt"
    why: "The router decrypts and starts a new TLS session, so it sees the traffic."
```

```quiz
question: "Why does a new Route need no DNS change?"
choices:
  - text: "A wildcard record for *.apps.<cluster>.<domain> already resolves every name there to the routers"
    correct: true
    why: "The router then picks the Route by Host header or SNI."
  - text: "OpenShift updates DNS automatically for each Route"
    why: "No per-Route record is created; the wildcard covers them."
  - text: "Routes use IP addresses, not names"
    why: "Routes are matched by host name."
```

## Egress IPs and egress firewalls

Many enterprise firewalls outside the cluster allow traffic by source address. In upstream Kubernetes, a pod's traffic leaving the cluster gets the source address of whatever node the pod happens to run on, which changes every time the pod is rescheduled. OpenShift solves this with **EgressIP**.

The stated aim is a consistent source address for services outside the cluster ([OVN-Kubernetes, Egress IP](https://github.com/ovn-kubernetes/ovn-kubernetes/blob/master/docs/features/cluster-egress-controls/egress-ip.md)).

It exists because two ideas of identity meet at the cluster's edge. Inside, a pod is known by its labels, and its address is disposable. Outside, a firewall has only the address, and somebody opened a ticket months ago to have it allowed. The feature gives the outside world the one thing it can check.

The feature costs a detour, since the traffic of every selected pod goes through one node before it leaves, and that node's link and health now matter to all of them. It also widens the meaning of the firewall's rule: whoever can place a pod under the selector gets the address, so the labels and namespaces have become part of the access control.

An `EgressIP` object names one or more spare addresses on the node subnet and a namespace (and optionally pod) selector. You label the nodes allowed to host those addresses with `k8s.ovn.org/egress-assignable=""`. OVN-Kubernetes assigns each egress address to one of those nodes. The diagram and the steps below it show what happens then:

```mermaid
flowchart LR
  P["pod in namespace<br/>finance · node3"] -->|"Geneve"| N1["egress node1<br/>holds 192.0.2.50"]
  N1 -->|"SNAT: source address<br/>192.0.2.50"| FW["enterprise firewall<br/>allows 192.0.2.50"]
```

1. Packets of the selected pods with a destination outside the cluster are rerouted through the egress node, even if the pod runs elsewhere.
2. The egress node rewrites the source address to the egress IP.
3. The egress node answers Address Resolution Protocol (ARP) requests for the egress IP on the physical network, so return traffic reaches it.
4. If the egress node fails, OVN-Kubernetes moves the address to another labeled node and announces it with gratuitous ARP.

A **gratuitous ARP** is an ARP message a host sends about its own address without being asked: "192.0.2.50 is at my MAC address". Switches update their MAC tables and neighbors update their ARP caches, so return traffic follows the address to its new node at once instead of waiting for old cache entries to expire.

<details class="deeper"><summary>Going deeper: EgressIP failover and EgressIP in a public cloud</summary>

The upstream OVN-Kubernetes documentation describes how an egress node is judged reachable: the control plane probes each egress-candidate node's management address (`ovn-k8s-mp0`) every 5 seconds, an interval that is hard-coded and can't be changed, either with a gRPC health check on a configured port (9107 in the example) or, without one, by expecting a "port unreachable" answer on TCP port 9.

A node that doesn't answer within the total timeout (`egressIPTotalTimeout`, default 1 second) has its egress IPs revalidated and moved to another usable node. A shorter timeout moves the address sooner after a real failure but also moves it on a brief hiccup.

In Amazon Web Services (AWS), Azure and Google Cloud the ARP step doesn't work: the cloud network delivers to an address only if the cloud has it registered on a virtual machine's network interface (see `platform-reading-cloud`). OpenShift therefore assigns egress IPs there through the cloud's API (the cloud-network-config-controller), and the cloud's per-node address limit caps them: OpenShift reports each node's remaining capacity in its `cloud.network.openshift.io/egress-ipconfig` annotation, and Red Hat's example is a provider limit of 10 addresses per node across 8 nodes, 80 egress IPs in all.

</details>

**EgressFirewall** is the other half. One `EgressFirewall` object per namespace (it must be named `default`) lists allow and deny rules by destination network, DNS name, or port, evaluated in order. It is the answer to "pods in namespace `dev` must not reach the production database subnet", which a NetworkPolicy can express only clumsily. OVN-Kubernetes turns it into ACLs on the cluster's egress path.

Rules are checked in the order they are listed: an earlier rule is processed before a later one, like a router's access list. A typical object for namespace `dev` has three rules: allow `dnsName: api.partner.example`, deny `10.20.0.0/16` (the production database subnet), then allow `0.0.0.0/0`. Put the deny after the catch-all allow and it never fires.

A `dnsName` rule depends on OVN-Kubernetes resolving the name itself, and the upstream documentation warns against relying on it in deny rules: if a node resolves the name differently from the control plane, traffic to a denied host can get through.

<details class="deeper"><summary>More egress tools: egress router pods and multicast</summary>

An **egress router pod** is a pod with a second interface on the node's physical network (attached with a macvlan interface) that forwards traffic with one fixed outside destination address. It predates EgressIP and suits legacy cases where an outside service allows exactly one address. **Multicast** between pods is off by default; a namespace annotation `k8s.ovn.org/multicast-enabled=true` turns it on for that namespace, and OVN then replicates multicast traffic between the namespace's pods.

</details>

```show
title: An EgressIP gives a namespace a fixed source address
text: A pod in namespace finance runs on node1; the EgressIP 192.0.2.50 is assigned to node2.
simplifies: Two nodes and one outside firewall; ARP is shown as one frame.
stage:
  nodes:
    pod: {at: [100, 320], kind: host, label: finance pod}
    node1: {at: [300, 200], kind: switch}
    node2: {at: [600, 200], kind: switch, label: node2 · egress}
    fw: {at: [900, 200], kind: router, label: outside firewall}
  links: [pod-node1, node1-node2, node2-fw]
simulate:
  - caption: The pod sends to an outside address. OVN reroutes the packet through node2, the egress node, though the pod runs on node1.
    send: [{path: [pod, node1, node2], label: "dst outside", color: "#e8590c"}]
  - caption: node2 rewrites the source to 192.0.2.50. The firewall can allow that one address, wherever the pod is scheduled.
    send: [{from: node2, to: fw, label: "src 192.0.2.50", color: "#e8590c"}]
  - caption: node2 answers ARP for 192.0.2.50, so replies come back to it. If node2 fails, the address moves to another labeled node with a gratuitous ARP.
    send: [{from: node2, to: fw, label: gratuitous ARP, color: "#1c7ed6"}]
```

```quiz
question: "Why do enterprises want EgressIP?"
choices:
  - text: "Outside firewalls allow by source address, and without it a pod's source is whichever node it runs on"
    correct: true
    why: "EgressIP keeps one fixed address per namespace, wherever the pods are."
  - text: "To make pods reachable from outside"
    why: "That's Routes or Services; EgressIP is about outbound traffic."
  - text: "To encrypt traffic leaving the cluster"
    why: "It only fixes the source address."
```

```quiz
question: "Pods in namespace dev must not reach the production database subnet. Which object fits best?"
choices:
  - text: "An EgressFirewall named default in namespace dev"
    correct: true
    why: "It lists allow and deny rules by destination network, DNS name or port."
  - text: "An EgressIP"
    why: "EgressIP changes the source address; it doesn't block destinations."
  - text: "A Route"
    why: "Routes publish inbound HTTP."
```

## Secondary networks with Multus

Upstream Kubernetes gives each pod exactly one network interface. OpenShift ships **Multus** by default, a "meta" CNI plugin that calls OVN-Kubernetes for the pod's primary `eth0` and then calls other plugins for additional interfaces, described by `NetworkAttachmentDefinition` objects. Common secondary interfaces are `macvlan` and `ipvlan` (the same kernel drivers Docker uses), a Linux `bridge`, and Single Root Input/Output Virtualization (SR-IOV) virtual functions, which hand a slice of a physical NIC straight into the pod: its packets bypass OVS and the node's software switching, so throughput and latency depend on the NIC rather than on the node's software switch.

A telecom or storage workload often uses `eth0` for Kubernetes traffic and a secondary SR-IOV interface for its data plane. Newer releases also add user-defined networks, which give a namespace its own isolated primary network inside OVN-Kubernetes.

```show
title: One pod, two interfaces from two plugins
text: Step through Multus giving a telecom pod OVN's eth0 and an SR-IOV interface for its data plane.
simplifies: One pod on one node; the plugins' own setup steps and the NetworkAttachmentDefinition's contents are left out.
stage:
  nodes:
    pod: {at: [80, 200], kind: host, label: telecom pod}
    brint: {at: [450, 60], kind: switch, label: br-int (OVS)}
    nic: {at: [820, 200], kind: switch, label: physical NIC}
  links: [pod-brint, brint-nic, pod-nic]
simulate:
  - caption: The pod starts. Multus, the meta plugin, first calls OVN-Kubernetes, which gives the pod its primary eth0, a port on br-int.
    ports: {pod:brint: {text: "eth0 · OVN", tone: info}}
  - caption: Multus then reads the NetworkAttachmentDefinition the pod asks for and calls the SR-IOV plugin. A virtual function, a slice of the physical NIC, goes straight into the pod.
    ports: {pod:nic: {text: SR-IOV VF, tone: info}}
  - caption: Kubernetes traffic, to Services and other pods, uses eth0 and the OVS pipeline, like any other pod's.
    send: [{path: [pod, brint, nic], label: Kubernetes traffic, color: "#1c7ed6"}]
  - caption: "The data plane uses the virtual function: its packets bypass OVS and the node's software switch, so the NIC sets its speed. In the end the pod has two interfaces, each from its own plugin."
    send: [{from: pod, to: nic, label: data plane, color: "#e8590c"}]
    ports: {pod:nic: {text: bypasses OVS, tone: ok}}
```

```quiz
question: "What does Multus add to a pod?"
choices:
  - text: "Extra interfaces from other CNI plugins, described by NetworkAttachmentDefinitions, beside OVN's eth0"
    correct: true
    why: "Multus is a meta plugin that calls several CNI plugins for one pod."
  - text: "A second Geneve tunnel"
    why: "Secondary interfaces are usually macvlan, ipvlan or SR-IOV, not Geneve."
  - text: "It replaces OVN-Kubernetes"
    why: "OVN-Kubernetes still provides the primary eth0."
```

## How OpenShift differs from upstream Kubernetes

| Topic | Upstream Kubernetes (`platform-kubernetes`) | OpenShift 4 |
|---|---|---|
| Network plugin | Your choice (Flannel, Calico, Cilium…) | OVN-Kubernetes, installed and owned by the Cluster Network Operator |
| Service implementation | `kube-proxy` with iptables, IP Virtual Server or nftables; or eBPF with some plugins | OVN load balancers in OVS; no `kube-proxy` |
| Publishing HTTP | Ingress or Gateway API, controller of your choice | Route object, HAProxy routers; Ingress converted to Routes |
| Default pod and Service networks | Set by your installer | `10.128.0.0/14` (per-node `/23`) and `172.30.0.0/16` |
| Pod-to-pod tunnel | Plugin-specific (VXLAN, IP-in-IP, none) | Geneve, UDP 6081, MTU minus 100 |
| Source address leaving the cluster | The node's address | Node address, or a fixed EgressIP per namespace |
| Egress allow or deny lists | NetworkPolicy egress rules (plugin-dependent) | EgressFirewall per namespace, plus AdminNetworkPolicy |
| Extra pod interfaces | Install Multus yourself | Multus built in; SR-IOV Network Operator available |
| Host networking for pods | Any pod can ask for `hostNetwork: true` | Blocked by the default `restricted-v2` security context constraint |
| Node network configuration | Secure Shell (SSH) in and edit files | Declarative, through the Kubernetes NMState Operator and MachineConfig |
| DNS | CoreDNS deployment | CoreDNS as a DaemonSet in `openshift-dns`, managed by the DNS Operator |

The last few rows are the ones that trip people up. OpenShift's default security context constraints, its lists of what a pod may ask for, stop an ordinary pod from using the host's network namespace, running privileged, or binding low ports on the node, so a manifest that worked on a home-built cluster can be rejected.

And because nodes run Red Hat Enterprise Linux CoreOS, which is managed as an image, a hand-made change to a file in `/etc` that a machine config manages is not rolled back but flagged: the node is marked degraded and can't be updated until someone corrects it, according to the documentation of OKD, the community distribution of Kubernetes that powers OpenShift ([OKD: Machine configuration](https://docs.okd.io/latest/machine_configuration/index.html)). Network changes go through operators.

**Why the node resists you.** The operating system image follows an idea its documentation calls controlled immutability: only a few settings of a machine can be changed, and from the cluster rather than on the machine, so that the cluster always holds the latest state of its nodes and can build another one like them ([OKD: Fedora CoreOS](https://docs.okd.io/latest/architecture/architecture-rhcos.html), the community edition's counterpart).

A daemon on each node also compares what is there with what the machine configuration says. When a managed file differs, the node is marked degraded: it keeps working, but it isn't updated until somebody puts it right ([OKD: Machine configuration](https://docs.okd.io/latest/machine_configuration/index.html)). So a quick edit may cost you nothing on the day and block an upgrade weeks later, when nobody remembers who made it.

**Why the pod is refused.** A security context constraint is the platform's list of what a pod may ask for: which user it runs as, which capabilities it holds, whether it may touch the host's directories or network. The administrator grants the wider lists by name, and the documentation tells them to do so with caution ([OKD: Security context constraints](https://docs.okd.io/latest/authentication/managing-security-context-constraints.html)). For a network engineer it means that a tool pod for debugging needs its rights granted first, and that a rejected pod is evidence about permissions, not about the network.

```show
title: A home-built cluster's habits meet OpenShift
text: Step through three things an admin used to upstream Kubernetes might try, and what OpenShift does with each.
simplifies: One node and one admin; the API server, its admission checks and the operators are each drawn as one box.
stage:
  nodes:
    you: {at: [40, 200], kind: host, label: admin}
    api: {at: [420, 40], kind: server, label: OpenShift API}
    op: {at: [420, 360], kind: server, label: operators}
    node: {at: [800, 200], kind: server, label: RHCOS node}
  links: [you-api, api-node, you-op, op-node, you-node]
simulate:
  - caption: "The admin applies a pod manifest with hostNetwork: true. The default restricted-v2 security context constraint rejects it, so the pod never starts."
    send: [{from: you, to: api, label: "hostNetwork: true", color: "#c92a2a", drop: restricted-v2 SCC}]
  - caption: The admin logs in to the node with SSH and edits by hand a file in /etc that a machine config manages. It works for now.
    send: [{from: you, to: node, label: edit /etc by hand, color: "#e8590c"}]
    ports: {node:you: {text: hand edit, tone: warn}}
  - caption: The machine config daemon on the node compares the file with the machine configuration, finds the difference and marks the node degraded. The node keeps working, but it can't be updated until someone corrects the file.
    ports: {node:you: {text: degraded, tone: bad}}
  - caption: "The supported way: describe the change declaratively, through the Kubernetes NMState Operator or a MachineConfig, and the operator applies it. In the end network changes go through operators."
    send: [{path: [you, op, node], label: declarative change, color: "#2b8a3e"}]
    ports: {node:you: null, node:op: {text: applied, tone: ok}}
```

```quiz
question: "A manifest that sets hostNetwork true works on a home-built cluster but is rejected on OpenShift. Why?"
choices:
  - text: "The default restricted-v2 security context constraint blocks host networking for ordinary pods"
    correct: true
    why: "OpenShift locks this down by default."
  - text: "OVN-Kubernetes doesn't support host networking"
    why: "The block comes from security policy, not the network plugin."
  - text: "Nodes have no network namespace"
    why: "They do; the pod just isn't allowed to share it."
```

## Where to look: `oc` against the Linux tools

Every Linux tool from `hostnet-linux-namespaces` still works on an OpenShift node, through a debug pod: `oc debug node/<node>` starts a privileged pod on that node, and `chroot /host` puts you in the node's own filesystem. The OVN tools run inside the `ovnkube-node` pod's containers.

| Question | Linux tool you know | OpenShift way |
|---|---|---|
| Which network plugin and cluster ranges? | — | `oc get network.config cluster -o yaml` |
| Is the network healthy? | — | `oc get co network` and `oc get pods -n openshift-ovn-kubernetes` |
| What does a node's switch look like? | `bridge link`, `ip link` | `ovs-vsctl show` on the node; `ovn-nbctl show` in the `nbdb` container of `ovnkube-node` |
| What are the forwarding rules? | `ip route`, `nft list ruleset` | `ovs-ofctl dump-flows br-int` (OpenFlow); `ovn-sbctl lflow-list` (logical flows) |
| Where would this packet go? | `ip route get` | `ovn-trace` against the logical topology, or `ovnkube-trace` on the cluster |
| How are Services translated? | `iptables -t nat -L` | `ovn-nbctl lb-list` |
| Where are the egress addresses? | `ip addr` | `oc get egressip` (shows the assigned node per address) |
| Published applications? | — | `oc get route -A`, `oc get ingresscontroller -n openshift-ingress-operator` |
| Capture traffic on a node | `tcpdump -i eth1` | `oc debug node/<node>`, then `tcpdump` on the NIC or on a pod's veth |

When you capture on the physical NIC, pod-to-pod traffic between nodes shows up as UDP port 6081 with the pod packet inside: Wireshark decodes Geneve and shows both the outer node addresses and the inner pod addresses.

```show
title: From your laptop to the OVN databases on a node
text: Step through the places the oc commands of this section reach, from the cluster's API down to a node's OVN containers.
simplifies: One node; the debug pod and ovnkube-node are drawn beside the node, though both run on it.
stage:
  nodes:
    you: {at: [40, 200], kind: host, label: "your shell, oc"}
    api: {at: [330, 200], kind: server, label: API server}
    node: {at: [620, 200], kind: server, label: node1}
    dbg: {at: [900, 60], kind: host, label: debug pod}
    ovnk: {at: [900, 340], kind: host, label: ovnkube-node pod}
  links: [you-api, api-node, node-dbg, node-ovnk]
simulate:
  - caption: "oc get co network asks the API whether the network's cluster operator is healthy, and oc get pods -n openshift-ovn-kubernetes lists the OVN-Kubernetes pods."
    send: [{from: you, to: api, label: oc get co network, color: "#1c7ed6"}]
  - caption: oc debug node/node1 has the API start a privileged debug pod on node1.
    send: [{path: [you, api, node, dbg], label: oc debug node/node1, color: "#1c7ed6"}]
    ports: {node:dbg: {text: privileged, tone: warn}}
  - caption: "Inside it, chroot /host puts you in node1's own filesystem: ovs-vsctl show lists br-int and br-ex, and tcpdump on the NIC shows Geneve on UDP 6081."
    ports: {dbg:node: {text: chroot /host, tone: info}}
  - caption: "The OVN tools run in the ovnkube-node pod's containers: ovn-nbctl show and ovn-nbctl lb-list read node1's northbound database. In the end each question has its own place to ask it."
    send: [{from: node, to: ovnk, label: ovn-nbctl in nbdb, color: "#2b8a3e"}]
    ports: {ovnk:node: {text: nbdb container, tone: ok}}
```

```quiz
question: "Where would you look to see how Services are translated on OpenShift?"
choices:
  - text: "ovn-nbctl lb-list, because Services are OVN load balancers"
    correct: true
    why: "There are no kube-proxy iptables rules to read."
  - text: "iptables -t nat -L on the node"
    why: "That shows kube-proxy rules on upstream clusters; OVN doesn't use them."
  - text: "oc get route"
    why: "Routes publish HTTP; ClusterIP Services live in OVN."
```

## What goes wrong and how you'd see it

| Symptom | Likely cause | What to check |
|---|---|---|
| Pods on the same node talk; pods on different nodes don't | UDP 6081 blocked between nodes by an outside firewall or security group | Capture on the NIC for UDP 6081; the platform firewall rules |
| Small requests work, large responses hang | Physical MTU lower than the cluster MTU plus 100 | `oc get network.config cluster -o yaml` MTU against the NIC MTU; `ping -M do -s` between nodes |
| Route returns the router's "application is not available" page | Route points at a Service with no ready endpoints, or wrong target port | `oc get endpoints <svc>`, the Route's `spec.to` and `spec.port` |
| Outside firewall sees the node address, not the egress IP | No node labeled egress-assignable, or the egress IP isn't on a node's subnet | `oc get egressip` (assigned node column empty?) |
| A static route added on a node is ignored by pods | Shared gateway mode bypasses the host routing table | `routingViaHost` in the network operator configuration |

```show
title: Same node works, across nodes fails
text: Step through the first row of the table above, pods that talk on one node but not across nodes.
simplifies: Two nodes and one outside firewall; the OpenFlow pipeline and the replies are left out.
stage:
  nodes:
    podA: {at: [60, 80], kind: host, label: pod A}
    podC: {at: [60, 330], kind: host, label: pod C}
    node1: {at: [300, 200], kind: switch, label: node1 br-int}
    fw: {at: [560, 200], kind: router, label: outside firewall}
    node2: {at: [820, 200], kind: switch, label: node2 br-int}
    podB: {at: [940, 60], kind: host, label: pod B}
  links: [podA-node1, podC-node1, node1-fw, fw-node2, node2-podB]
simulate:
  - caption: Pod A sends to pod C on the same node. node1's br-int delivers it without leaving the node, so no tunnel is involved and it works.
    send: [{path: [podA, node1, podC], label: same node, color: "#2b8a3e"}]
  - caption: Pod A sends to pod B on node2. node1 wraps it in Geneve, UDP destination port 6081, between the node addresses, and an outside firewall drops it.
    send: [{path: [podA, node1, fw, node2], label: "Geneve, UDP 6081", color: "#e8590c", drop: UDP 6081 blocked}]
  - caption: "A capture on each node's NIC for UDP 6081 shows the packets leaving node1 and never reaching node2: the loss is between the nodes, not in either one."
    ports: {node1:fw: {text: 6081 seen out, tone: info}, node2:fw: {text: nothing in, tone: bad}}
  - caption: Once the platform's firewall rules allow UDP 6081 between the nodes, Geneve passes and pod A reaches pod B.
    send: [{path: [podA, node1, fw, node2, podB], label: "Geneve, UDP 6081", color: "#2b8a3e"}]
    ports: {node1:fw: null, node2:fw: {text: 6081 allowed, tone: ok}}
```

```quiz
question: "Pods on the same node talk, but pods on different nodes don't. What do you check first?"
choices:
  - text: "Whether UDP port 6081 (Geneve) is blocked between nodes"
    correct: true
    why: "Cross-node pod traffic rides Geneve; same-node traffic doesn't."
  - text: "The Route's target port"
    why: "Routes are about inbound HTTP, not pod-to-pod."
  - text: "The EgressIP assignment"
    why: "EgressIP affects traffic leaving the cluster."
```

## Seen in a running lab

No lab here runs OpenShift, but `platform-kubernetes-pod-network` shows the same pattern with
flannel's VXLAN overlay instead of Geneve: a pod-to-pod packet across nodes, wrapped in UDP between
the node addresses. The k3s nodes cp (`192.168.1.10`) and w2 (`192.168.2.12`) sit on different leaves
of a routed fabric. After the lab's first task, pod `cli` (`10.42.0.3`, on cp) fetches a page from a
web pod (`10.42.1.2`, on w2), captured on the spine's link to cp's leaf:

```text
spine1# tcpdump -nni eth1 -v udp port 8472
04:57:38.149091 IP (tos 0x0, ttl 63, id 6394, offset 0, flags [none], proto UDP (17), length 110)
    192.168.1.10.53889 > 192.168.2.12.8472: OTV, flags [I] (0x08), overlay 0, instance 1
IP (tos 0x0, ttl 63, id 59208, offset 0, flags [DF], proto TCP (6), length 60)
    10.42.0.3.53442 > 10.42.1.2.80: Flags [S], cksum 0x64d5 (correct), seq 1580512895, win 56460, options [mss 9410,sackOK,TS val 1904835303 ecr 0,nop,wscale 7], length 0
04:57:38.149175 IP (tos 0x0, ttl 62, id 51189, offset 0, flags [none], proto UDP (17), length 110)
    192.168.2.12.40600 > 192.168.1.10.8472: OTV, flags [I] (0x08), overlay 0, instance 1
IP (tos 0x0, ttl 63, id 0, offset 0, flags [DF], proto TCP (6), length 60)
    10.42.1.2.80 > 10.42.0.3.53442: Flags [S.], cksum 0x434d (correct), seq 38041897, ack 1580512896, win 56388, options [mss 9410,sackOK,TS val 2477789857 ecr 1904835303,nop,wscale 7], length 0
...
```

Each packet prints twice: the outer header first, then, indented, the pod's own packet inside it. The
outer addresses are the two nodes, with UDP destination port 8472 (flannel's VXLAN port; tcpdump
labels it OTV, for Overlay Transport Virtualization, an older protocol) and `instance 1`, the VXLAN network identifier. The inner addresses are the two pods,
and they appear nowhere in the fabric's routing tables.

The outer packet is 110 bytes for a 60-byte
inner packet: 50 bytes of VXLAN overhead, against the 100 bytes OpenShift budgets for Geneve. The
outer source ports differ, 53889 one way and 40600 the other: RFC 7348 §5 recommends taking the
VXLAN source port from a hash of the inner packet's headers, the same idea RFC 8926 applies to
Geneve, so the fabric's ECMP can spread tunneled flows.

```show
title: The capture above, step by step
text: Step through the SYN from cli on cp to the web pod on w2, and its SYN-ACK, as the spine saw them.
simplifies: One spine and two leaves; only the first two packets of the connection are shown.
stage:
  nodes:
    cli: {at: [40, 340], kind: host, label: cli 10.42.0.3}
    cp: {at: [40, 160], kind: server, label: cp 192.168.1.10}
    leaf1: {at: [280, 160], kind: switch, label: cp's leaf}
    spine: {at: [500, 40], kind: switch, label: spine1}
    leaf2: {at: [720, 160], kind: switch, label: w2's leaf}
    w2: {at: [960, 160], kind: server, label: w2 192.168.2.12}
    web: {at: [960, 340], kind: host, label: web 10.42.1.2}
  links: [cli-cp, cp-leaf1, {a: leaf1, b: spine, b_if: eth1}, spine-leaf2, leaf2-w2, w2-web]
start:
  ports: {spine:eth1: {text: tcpdump here, tone: info}}
simulate:
  - caption: cli sends a TCP SYN to 10.42.1.2 port 80. cp wraps it in VXLAN, outer source 192.168.1.10, outer destination 192.168.2.12, UDP destination port 8472.
    send: [{from: cli, to: cp, label: SYN to 10.42.1.2}, {path: [cp, leaf1, spine, leaf2, w2], label: VXLAN UDP 8472, color: "#e8590c", at: 0.4}]
  - caption: "The spine sees a 110-byte outer packet around the 60-byte pod packet: 50 bytes of VXLAN overhead, against the 100 bytes OpenShift budgets for Geneve."
    ports: {spine:eth1: {text: 110 = 60 + 50, tone: info}}
  - caption: w2 strips the outer headers and delivers the SYN to the web pod, which answers with a SYN-ACK.
    send: [{from: w2, to: web, label: SYN}, {from: web, to: w2, label: SYN-ACK, at: 0.4}]
  - caption: "w2 wraps the SYN-ACK with outer source port 40600, where cp used 53889; RFC 7348 recommends taking that port from a hash of the inner headers, so ECMP can spread flows. In the end the pod addresses never appear in the fabric's routing tables."
    send: [{path: [w2, leaf2, spine, leaf1, cp], label: "VXLAN, src port 40600", color: "#e8590c"}]
```

```quiz
question: "In the capture, which addresses do the fabric's routers need routes for to carry pod traffic between cp and w2?"
choices:
  - text: "Only the node addresses, 192.168.1.10 and 192.168.2.12"
    correct: true
    why: "The fabric forwards on the outer header, which carries the node addresses; the pod addresses ride inside the tunnel."
  - text: "The pod addresses 10.42.0.3 and 10.42.1.2"
    why: "The pod addresses are in the inner packet, and they appear nowhere in the fabric's routing tables."
  - text: "Both, because VXLAN needs the inner addresses routed too"
    why: "Only the endpoints of the tunnel read the inner packet; the routers between them see one UDP packet between two nodes."
```

```quiz
question: "The same 60-byte pod packet crossed an OpenShift cluster instead of flannel. How does OpenShift account for the tunnel's cost?"
choices:
  - text: "It budgets 100 bytes for Geneve: the cluster MTU is the hardware MTU minus 100"
    correct: true
    why: "Red Hat's documented rule reserves 100 bytes, more than the 58 bytes the headers add on an IPv4 underlay, which leaves room for an IPv6 underlay and longer options."
  - text: "50 bytes, the same as flannel's VXLAN"
    why: "50 is VXLAN's overhead, and the old OpenShift SDN plugin's figure; OVN-Kubernetes uses Geneve with options."
  - text: "Nothing, because Geneve fragments large packets"
    why: "Tunnels don't fragment pod traffic for you; the pod MTU is lowered instead."
```

## Summary

- OpenShift ships one answer for each networking choice and has operators keep it in place. You change an operator's configuration object, not the thing the operator owns.
- OVN-Kubernetes writes a logical network of switches, routers and load balancers into a database, and OVN compiles it into OpenFlow rules in the Open vSwitch of every node.
- In interconnect mode each node is its own zone. The sending node's router picks the way to the other node, and that node's router finds the pod.
- Pod traffic between nodes travels in Geneve, UDP port 6081. The pod MTU is the hardware MTU minus 100, so 1,400 bytes on a 1,500-byte network.
- There is no kube-proxy. A Service is an OVN load balancer, so its translation doesn't show up in iptables.
- In shared gateway mode, the default, pod traffic leaves without visiting the node's routing table; in local gateway mode the host's routes and filters apply.
- A Route publishes an application by host name through HAProxy routers. Its termination type decides where TLS ends: at the router, at the pod, or at both.
- An EgressIP gives selected pods one fixed source address outside the cluster, and an EgressFirewall lists where a namespace may send traffic.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Operator | A controller that owns a piece of the cluster's configuration and reverts edits made around it | Concepts for this lesson |
| Open vSwitch | A software switch that forwards by flow rules | Concepts for this lesson |
| OVN | The layer that compiles a logical network into Open vSwitch's flow rules | Concepts for this lesson |
| Zone | One node with its own northbound and southbound databases, in interconnect mode | The OVN logical network |
| Cluster router | The logical router each node runs for its own zone | The OVN logical network |
| Transit switch | The logical switch on which the cluster routers of all zones meet | The OVN logical network |
| Gateway router | A node's logical router for traffic that leaves the cluster; it does the source NAT | The OVN logical network |
| Geneve | The tunnel between nodes, with room for options that carry OVN's metadata | A pod-to-pod packet across nodes |
| Shared and local gateway | The two ways pod traffic leaves a node: straight from OVS, or through the host's kernel | Gateway modes: how traffic leaves a node |
| Route | OpenShift's object that sends requests for a host name to a Service | Routes: publishing an application |
| EgressIP | A fixed source address for the outgoing traffic of selected pods | Egress IPs and egress firewalls |
| Multus | A meta plugin that calls other plugins to give a pod extra interfaces | Secondary networks with Multus |

## Check your understanding

1. Pod A on node1 sends a packet with destination address of pod B on node2. Which device performs the routing decision, and where does it run?

   <details class="deeper"><summary>Answer</summary>

   The logical `ovn_cluster_router`, and every node runs its own: its rules are compiled into OpenFlow on node1's `br-int`, so node1 decides which node the packet goes to in the same pass as the switching and ACL checks, then encapsulates it in Geneve with node2's address as the outer destination. On node2, that node's router makes the last decision, which pod port to deliver to.

   </details>

2. Your physical network has a 1,500-byte MTU. What MTU do pods get on OVN-Kubernetes, and what would they get on the old OpenShift SDN plugin?

   <details class="deeper"><summary>Answer</summary>

   1,400 bytes with OVN-Kubernetes (Geneve overhead counted as 100 bytes) and 1,450 with OpenShift SDN (VXLAN, 50 bytes).

   </details>

3. A bank's mainframe accepts connections only with source address `192.0.2.50`. The client pods run on any of ten nodes. What two OpenShift objects or settings make this work?

   <details class="deeper"><summary>Answer</summary>

   An `EgressIP` object with `192.0.2.50`, selecting the client pods' namespace, and the `k8s.ovn.org/egress-assignable` label on at least one node (two for failover) whose subnet contains that address. Pod traffic is steered through the node holding the address and source-NATed to it.

   </details>

4. A service must keep its own TLS certificate and private key inside its pod, and the router must not decrypt traffic. Which Route termination do you choose, and how does the router still know where to send the connection?

   <details class="deeper"><summary>Answer</summary>

   `passthrough`. The router reads the unencrypted SNI host name in the TLS ClientHello and forwards the whole TCP stream to a matching pod without decrypting it.

   </details>

5. Why does `iptables -t nat -L` on an OpenShift node not show the Service rules you'd see on your `platform-kubernetes` cluster?

   <details class="deeper"><summary>Answer</summary>

   OpenShift's OVN-Kubernetes does not run `kube-proxy`. Services are OVN load balancers, compiled into OVS flows, so you inspect them with `ovn-nbctl lb-list` or `ovs-ofctl dump-flows br-int`.

   </details>

## Where you'll see this

- `hostnet-linux-namespaces`: the veth pairs, bridges and NAT that OVN-Kubernetes automates.
- `platform-docker`: macvlan and ipvlan, the same drivers Multus attaches as secondary interfaces.
- `platform-kubernetes`: pods, Services, `kube-proxy` and NetworkPolicy on upstream Kubernetes, the baseline this reading compares against.
- `dc-reading-vxlan-evpn-l2`: overlay tunnels and their MTU cost, with VXLAN instead of Geneve.
- `platform-reading-cloud`: where OpenShift usually runs, and why its UDP 6081 traffic needs a security group rule.

## Reference

- [Red Hat OpenShift 4.19, *Installing on a single node*: Requirements for installing OpenShift on a single node](https://docs.redhat.com/en/documentation/openshift_container_platform/4.19/html/installing_on_a_single_node/preparing-to-install-sno): minimum 8 vCPUs, 16 GB of RAM and 120 GB of storage, more if operators are added at install time (opening paragraphs)
- [Red Hat OpenShift 4.19 release notes](https://docs.redhat.com/en/documentation/openshift_container_platform/4.19/html/release_notes/ocp-4-19-release-notes): Gateway API for cluster ingress Generally Available, the Ingress Operator managing the Gateway API CRDs, Gateway API 1.2.1 and OpenShift Service Mesh 3, HAProxy as the default Ingress Controller (Routes)
- [RFC 7348 §5](https://www.rfc-editor.org/rfc/rfc7348.html#section-5): the VXLAN header, and the outer UDP source port taken from a hash of the inner packet (Seen in a running lab)
- [OpenShift Container Platform 4 documentation, Networking: About the OVN-Kubernetes network plugin](https://docs.redhat.com/en/documentation/openshift_container_platform/): architecture, interconnect mode, MTU (hardware MTU minus 100), gateway modes
- OpenShift documentation, *Configuring an egress IP address* and *Configuring an egress firewall for a project*: EgressIP, the `egress-assignable` label, EgressFirewall rules
- OpenShift documentation, *Configuring Routes* and *Ingress Operator*: Route termination types, router sharding, ingress-to-route conversion
- OpenShift 4.17 release notes and the 4.16 *Migrating from the OpenShift SDN network plugin* guide: SDN removal and migration
- [OVN-Kubernetes project documentation](https://ovn-kubernetes.io/): logical topology (node switches, `ovn_cluster_router`, join and transit switches, gateway routers)
- [ovn-architecture(7)](https://www.ovn.org/support/dist-docs/ovn-architecture.7.html): northbound and southbound databases, `ovn-northd`, `ovn-controller`, tunnel metadata
- [RFC 8926](https://www.rfc-editor.org/rfc/rfc8926.html) §3: Geneve header and UDP port 6081; §3.3 source port from a hash of the inner headers; §3.4 8-byte base header, Protocol Type 0x6558; §3.5 4-byte option header
- [RFC 6598](https://www.rfc-editor.org/rfc/rfc6598.html): the 100.64.0.0/10 shared address space the join and transit subnets come from
- [OpenShift Container Platform 4.19, *Configuring OVN-Kubernetes internal IP address subnets*](https://docs.redhat.com/en/documentation/openshift_container_platform/4.19/html/ovn-kubernetes_network_plugin/configure-ovn-kubernetes-subnets): defaults `100.64.0.0/16` and `100.88.0.0/16`, no overlap, install-time setting since 4.17
- [OVN-Kubernetes, *Network Topology*](https://github.com/ovn-kubernetes/ovn-kubernetes/blob/master/docs/design/topology.md) and [*Gateway Modes*](https://github.com/ovn-kubernetes/ovn-kubernetes/blob/master/docs/design/gateway-modes.md): per-node zones, node switch, cluster router, join and transit switches; shared and local gateway paths, `ovn-k8s-mp0`, when to use which
- [OVN-Kubernetes, *Egress IP*](https://github.com/ovn-kubernetes/ovn-kubernetes/blob/master/docs/features/cluster-egress-controls/egress-ip.md) (§ Egress IP reachability) and [*EgressFirewall*](https://github.com/ovn-kubernetes/ovn-kubernetes/blob/master/docs/features/network-security-controls/egress-firewall.md): probe method (TCP port 9 or gRPC), the hard-coded 5-second probe interval, `egressIPTotalTimeout` (default 1 second); rule order and the DNS-name caution
- [OKD 4.20, *Configuring an egress IP address*](https://docs.okd.io/4.20/networking/ovn_kubernetes_network_provider/configuring-egress-ips-ovn.html) (public cloud section): cloud API assignment, per-node capacity, the `egress-ipconfig` annotation
- [OKD 3.9, *Routes*](https://docs.okd.io/3.9/architecture/networking/routes.html): cookies, `disable_cookies`, `timeout` and `ROUTER_DEFAULT_SERVER_TIMEOUT` (30 s), `ROUTER_TCP_BALANCE_SCHEME` (`source`), `insecureEdgeTerminationPolicy` values; [Red Hat Bugzilla 2015829](https://bugzilla.redhat.com/show_bug.cgi?id=2015829): `leastconn` before 4.8, `random` from 4.8, reverted for 4.8 and 4.9
- [Red Hat knowledge base, *How to change ROUTER_LOAD_BALANCE_ALGORITHM in OpenShift Container Platform 4?*](https://access.redhat.com/solutions/6212031): `random` as the current default for non-passthrough Routes
- [Red Hat knowledge base, *How to configure OVN-Kubernetes internal IP address subnets at install time or post-installation*](https://access.redhat.com/solutions/7084180): install-time setting from 4.17 through a manifest, conflicts with infrastructure networks
- [Red Hat OpenShift 4.19, *CIDR range definitions*](https://docs.redhat.com/en/documentation/openshift_container_platform/4.19/html/networking_overview/cidr-range-definitions): host prefix `/23`, 510 pod addresses per node
- [Red Hat OpenShift 4.19, *CloudPrivateIPConfig*](https://docs.redhat.com/en/documentation/openshift_container_platform/4.19/html/network_apis/cloudprivateipconfig-cloud-network-openshift-io-v1) and [cloud-network-config-controller](https://github.com/openshift/cloud-network-config-controller): egress IPs assigned to the VM's NIC through the cloud API
- [Red Hat build of MicroShift 4.12, *Troubleshooting*](https://docs.redhat.com/en/documentation/red_hat_build_of_microshift/4.12/html/troubleshooting/microshift-troubleshooting): OVN-Kubernetes host rules (`OVN-KUBE-NODEPORT` from the `OUTPUT` chain)
- [Open vSwitch, *Open vSwitch Datapath Development Guide*](https://docs.openvswitch.org/en/latest/topics/datapath/): upcalls on a flow miss, wildcarded kernel flows; [ovs-dpctl(8)](https://www.openvswitch.org/support/dist-docs/ovs-dpctl.8.txt): `dump-flows`
- [ovn-nb(5)](https://www.ovn.org/support/dist-docs/ovn-nb.5.html), *Load_Balancer* table: stateful VIP rewrite, `selection_fields` and `dp_hash`, `affinity_timeout`
- [ovn-architecture(7)](https://www.ovn.org/support/dist-docs/ovn-architecture.7.html), *Tunnel Encapsulations*: datapath in the Geneve VNI; option class `0x0102`, type `0x80`, 1 + 15 + 16-bit layout
- [RFC 8926 §2](https://www.rfc-editor.org/rfc/rfc8926.html#section-2), J. Gross, I. Ganga and T. Sridhar, editors, November 2020: why Geneve sets no control plane and why it has options (A pod-to-pod packet across nodes)
- [Red Hat blog, *Kubernetes Ingress vs OpenShift Route*](https://www.redhat.com/en/blog/kubernetes-ingress-vs-openshift-route), Siamak Sadeghianfar, 18 September 2018: Routes before Ingress, their influence on it, Ingress support since 3.10 (Introduction)
- [OKD, *Fedora CoreOS*](https://docs.okd.io/latest/architecture/architecture-rhcos.html): controlled immutability (How OpenShift differs)
- [OKD, *Machine configuration*](https://docs.okd.io/latest/machine_configuration/index.html): configuration drift detection and degraded nodes (How OpenShift differs)
- [OKD, *Managing security context constraints*](https://docs.okd.io/latest/authentication/managing-security-context-constraints.html): what a constraint controls (How OpenShift differs)
