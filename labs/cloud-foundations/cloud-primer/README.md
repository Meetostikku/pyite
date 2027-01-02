# Cloud networking: the map, and how PYITE builds a cloud

## Introduction

**What a cloud network is.** When you start a virtual machine (VM) in a public cloud, everything beyond its
`eth0` belongs to the provider, and you never log in to it. Instead you describe the network you want as
objects, such as a subnet, a route or a firewall rule, and send them to the provider's Application
Programming Interface (API). The provider's software then programs every host your VMs run on, and those
hosts move the packets. The problem this solves is sharing: many customers' VMs run on the same physical
hosts, and each customer needs a private network of its own, isolated from every other customer, with its
own addresses, routes and filters.

**Where it came from.** Jeff Barr announced the limited beta of Amazon Elastic Compute Cloud (EC2) on the Amazon Web Services (AWS) blog on 25 August 2006; it ran on the Xen virtual machine monitor ([Barr, 2006](https://aws.amazon.com/blogs/aws/amazon_ec2_beta/)). Its network, later called EC2-Classic, was flat: Werner Vogels later described it as one 10.0.0.0/8 network shared with other customers, with security groups and public addresses assigned when an instance started ([Vogels, 2023](https://www.allthingsdistributed.com/2023/09/farewell-ec2-classic.html)).

On 25 August 2009 Barr announced Amazon Virtual Private Cloud (VPC), also as a limited beta: a logically isolated set of instances joined to the customer's own network by an Internet Protocol Security (IPsec) virtual private network (VPN), with all internet-bound traffic sent across that VPN and out through the customer's firewall; there was no internet gateway, and the instances had no internet-facing addresses ([Barr, 2009](https://aws.amazon.com/blogs/aws/introducing-amazon-virtual-private-cloud-vpc/)). In Barr's later words, Amazon VPC let customers connect their instances to their corporate networks, control Internet Protocol (IP) address ranges and build more sophisticated topologies ([Barr, 2021](https://aws.amazon.com/blogs/aws/ec2-classic-is-retiring-heres-how-to-prepare/)).

The pieces this module builds by hand arrived on 14 March 2011, except the subnets, which the beta already had: route tables (a main table in each VPC and further tables you attach to subnets), the internet gateway, network access control lists (ACLs), security groups with outbound rules, and Network Address Translation (NAT) instances ([Barr, 2011](https://aws.amazon.com/blogs/aws/new-approach-amazon-ec2-networking/)). AWS completed the retirement of EC2-Classic in 2023 ([Barr, 2021](https://aws.amazon.com/blogs/aws/ec2-classic-is-retiring-heres-how-to-prepare/)). Every major provider now describes its virtual network as software objects you create through an API.

**Where it's used today.** This is the network anyone meets the first time they start a VM in one of the
three largest clouds. In AWS, you have a default VPC in each AWS Region from the
start, with a public subnet in each Availability Zone and an internet gateway, so you can launch EC2
instances into it at once ([AWS, *Default VPCs*](https://docs.aws.amazon.com/vpc/latest/userguide/default-vpc.html)).
Microsoft calls Azure Virtual Network the fundamental building block for your private network in Azure
([Microsoft Learn, *What is Azure Virtual Network?*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-networks-overview)).
In Google Cloud, unless you disable it, each new project starts with a default VPC network
([Google Cloud, *VPC networks*](https://docs.cloud.google.com/vpc/docs/vpc)).

**Where this lesson fits.** This is the first lesson of the Cloud networking area and of its first
module, `cloud-foundations`. It draws the map of the area's seven modules, splits a cloud network into the
API that stores objects and the software that forwards packets, and shows how PYITE builds both so that you
can read them. The reading `platform-reading-cloud` comes next and explains each construct in AWS, Azure
and Google Cloud. Then the series `platform-cloud-vpc` and `platform-cloud-connect` build those constructs
by hand, and `platform-cloud-troubleshooting` closes the module with tickets.

## Before you start

This area builds on lessons from three others, and doesn't teach them again:

- **Linux:** `hostnet-linux-stack` (interfaces, addresses, routes, the kernel's routing decision) and
  `hostnet-linux-namespaces` (a network namespace, a virtual cable between two of them).
- **Networking:** `services-nat` (Network Address Translation (NAT): source and destination translation, connection
  tracking), `services-acls` (access control lists (ACLs): stateless lists against stateful filters),
  `routing-vrf-lite` (Virtual Routing and Forwarding (VRF): more than one routing table on one router) and
  `bgp-ebgp-fundamentals` (Border Gateway Protocol (BGP): an external session, eBGP, between two routers).
- **Automation:** `auto-iac-intro` and `auto-opentofu` (plan, apply, state, modules, drift). This module
  doesn't use OpenTofu; the modules after it do, and they teach the cloud resources, not the tool.

## The big picture

You've already seen the inside of a VM in the cloud: it has an `eth0`, an address, a default route and a
Domain Name System (DNS) server, like any Linux host. What a cloud adds sits outside that interface, and you never log in to it.
You can't run `ip route` on the router of a Virtual Private Cloud (VPC, your private network in the cloud) or capture on an internet gateway.

You describe what you want as
**objects** (a subnet, a route, a security group rule) and send them to the provider's Application
Programming Interface (API). The provider's software then programs every host your VMs run on, and those
hosts move the packets.

**What this buys us — and what it costs.** Describing the network as API objects lets one change propagate
across every physical host that runs your virtual machines (VMs), and enforces firewall and routing outside the guest operating system. The trade-off is visibility and
immediacy. You cannot run a packet capture on a managed gateway, and an API call succeeding may mean the provider stored your intent before every host has applied it.

When a change fails to take effect, one diagnostic question is whether the control plane stored it or whether the data plane has not caught up.

That split is the whole subject. Every module in this area asks one question in a different place: "I asked
the API for this object; what does a packet do now, and why?" To answer it you need to know what each object
turns into underneath. That is what PYITE builds in your lab: the "underneath", out of Linux and FRR (FRRouting,
the routing software the labs run: "a free and open source Internet routing protocol suite for Linux and Unix platforms", [FRRouting](https://www.frrouting.org/)), so that you can read it.

```show
title: "One object, from the API to the packet"
text: "Simulated: someone adds a route to a VPC route table. The API stores it; software on each host turns it into forwarding state; only then does a packet follow it."
simplifies: "One host stands for the hundreds a real VPC spans, and the mapping service and the host's agent are each one box."
stage:
  nodes:
    you: {at: [80, 60], icon: "👤", label: "you: console or code"}
    api: {at: [380, 60], kind: cloud, label: "the provider's API"}
    agent: {at: [680, 60], kind: router, label: "control software"}
    host: {at: [680, 260], kind: switch, label: "host's virtual switch"}
    vm: {at: [380, 260], kind: host, label: "your VM"}
    dst: {at: [960, 260], kind: host, label: "destination"}
  links: [you-api, api-agent, agent-host, vm-host, host-dst]
tables:
  "where the route lives":
    columns: [place, holds]
    rows: []
simulate:
  - caption: "You call the API: CreateRoute, 0.0.0.0/0 to the NAT gateway, in rt-private. The API checks it and stores it. No packet has moved yet."
    send: [{from: you, to: api, label: "CreateRoute", color: "#1c7ed6"}]
    tables: {"where the route lives": {set: [["the API", "the route, as an object"]]}}
  - caption: "The provider's control software reads the change and works out what each host must hold for the subnets on it."
    send: [{from: api, to: agent, label: "route changed", color: "#1c7ed6"}]
  - caption: "It pushes forwarding state to the host's virtual switch. This part is the provider's own, and mostly unpublished."
    send: [{from: agent, to: host, label: "forwarding entry", color: "#1c7ed6"}]
    tables: {"where the route lives": {set: [["the host", "a forwarding entry"]]}}
  - caption: "Now your VM's packet for the Internet meets that entry on the host and goes where the route says. A route the API stored but no host holds yet would do nothing."
    send: [{path: [vm, host, dst], label: "packet", color: "#e8590c"}]
```

## Concepts for this lesson

- **Control plane and data plane.** The control plane decides; the data plane forwards. In a cloud the
  control plane is the API and the software behind it, and the data plane is the software switch on every
  host. `routing` taught the same split inside one router; a cloud spreads it over a data center.
- **Construct.** One kind of object in the API: a VPC, a subnet, a route table, a security group, a NAT
  gateway, a peering connection, a transit gateway. This area uses AWS's names, because AWS's are the ones
  most people meet first, and gives Azure's and Google Cloud's in a table in every lab.
- **Model.** What PYITE builds to stand in for a construct, such as an `ip rule` for a route table
  association. A model is faithful in what a packet sees, and differs elsewhere. Every lab ends with a table,
  "The real cloud against what we built", that says where.
- **Mock API.** A program that answers a provider's API calls the way the provider would, and stores the
  objects, but runs no real service. The later modules use one, moto, so that real OpenTofu code with the real
  AWS provider runs in your lab, offline.
- **Reconciler.** A program that compares what is stored (the desired state) with what is there (the actual
  state) and makes the second match the first, over and over. Kubernetes controllers and cloud control planes
  both work this way. If an update is missed or a controller restarts, the next pass notices the difference and corrects it.

<details class="deeper"><summary>Going deeper: how real cloud hosts run the data plane</summary>

In a real public cloud, the software switch on each physical host has to enforce routing, tunneling, stateful
filtering, and rate limits for dozens of tenants without stealing central processing unit (CPU) time from
customer VMs. Each major provider solved this differently:

- **AWS Nitro System.** Early EC2 hosts ran device models, including networking, in a privileged domain (Dom0) on the host CPU. Starting with the C5 instance type in 2017, Nitro moved those functions onto dedicated cards ([AWS, Nitro journey](https://docs.aws.amazon.com/whitepapers/latest/security-design-of-aws-nitro-system/the-nitro-system-journey.html)). The Nitro Card for VPC has its own system on a chip with purpose-built firmware, connects over Peripheral Component Interconnect Express (PCIe), and on recent versions encrypts VPC traffic to other Nitro-equipped hosts; the Nitro Hypervisor has no networking stack. AWS says the cards' hardware is designed by Annapurna Labs, which Amazon acquired in 2015 after a partnership in the early phases of Nitro's development ([AWS, Nitro whitepaper](https://docs.aws.amazon.com/whitepapers/latest/security-design-of-aws-nitro-system/the-components-of-the-nitro-system.html)).
- **Azure Virtual Filtering Platform (VFP).** Microsoft built a programmable host virtual switch so that multiple independent network controllers can program policy for a VM's virtual network interface ([Firestone, 2017](https://www.usenix.org/conference/nsdi17/technical-sessions/presentation/firestone)). Later, Azure SmartNICs based on field-programmable gate arrays (FPGAs) offloaded host networking to hardware; the 2018 paper says every new Azure server had carried one since late 2015 ([Firestone et al., 2018](https://www.usenix.org/conference/nsdi18/presentation/firestone)).
- **Google Andromeda.** Google runs an on-host software datapath whose fast path bypasses the operating system, while CPU-intensive work with higher latency targets runs on coprocessor
  threads. That keeps feature growth separate from fast-path performance, since many features can be implemented on the coprocessor path alone ([Dalton et al., 2018](https://www.usenix.org/conference/nsdi18/presentation/dalton)).

**When the host data planes were presented.** Daniel Firestone of Microsoft presented VFP at the 14th Symposium on Networked Systems Design and Implementation in Boston in March 2017, reporting it deployed on more than one million hosts for over four years ([Firestone, 2017](https://www.usenix.org/conference/nsdi17/technical-sessions/presentation/firestone)).

Amin Vahdat, then a Google Distinguished Engineer, announced on 2 April 2014 that Andromeda already powered two Compute Engine zones, us-central1-b and europe-west1-a, with all zones to move over in the following months ([Vahdat, 2014](https://cloudplatform.googleblog.com/2014/04/enter-andromeda-zone-google-cloud-platforms-latest-networking-stack.html)); Michael Dalton and colleagues published its design at the Symposium on Networked Systems Design and Implementation in April 2018 ([Dalton et al., 2018](https://www.usenix.org/conference/nsdi18/presentation/dalton)).

</details>

```show
title: "A reconciler only applies the difference"
text: "Simulated: a reconciler loop between the stored objects (the desired state) and one node's forwarding state (the actual state). The route is rt-private's default route to the NAT gateway."
simplifies: "One object and one node; a real control plane runs this loop for thousands of objects and hosts at once."
tables:
  "desired (stored)":
    columns: [object, value]
    rows:
      - [rt-private default route, via NAT gateway]
  "actual (on the node)":
    columns: [entry, value]
    rows: []
stage:
  nodes:
    api: {at: [100, 200], kind: cloud, label: "stored objects"}
    rec: {at: [500, 60], kind: server, label: "reconciler"}
    node: {at: [900, 200], kind: router, label: "data plane node"}
  links: [api-rec, rec-node]
simulate:
  - caption: "The reconciler reads the desired state and the node's actual state. The route is stored, but the node doesn't hold it yet."
    send: [{from: rec, to: api, label: read desired, color: "#1c7ed6"}, {from: rec, to: node, label: read actual, color: "#1c7ed6", at: 0.4}]
  - caption: "They differ by one entry, so it applies exactly that one, and nothing else."
    send: [{from: rec, to: node, label: add default via NAT gw, color: "#2b8a3e"}]
    tables: {"actual (on the node)": {set: [["default route", via NAT gateway]]}}
  - caption: "Next time round, desired and actual match, so it does nothing. Running a reconciler twice is safe; that is the point of the design."
    send: [{from: rec, to: node, label: read actual, color: "#1c7ed6"}]
```

## The area, module by module

The order follows what each module needs. This module builds every basic construct by hand, so you know what
Linux does underneath. Every module after it asks for the same constructs through the API and adds one new
area.

| Module | Teaches | Needs first |
|---|---|---|
| `cloud-foundations` (this one) | no layer 2, route tables, internet and NAT gateways, security groups and network ACLs, load balancers; peering, a transit gateway, a site-to-site Virtual Private Network (VPN); all built by hand | Linux, NAT, ACLs, VRFs, eBGP |
| Designing a cloud network | address plans for many VPCs, availability zones, IPv6, overlapping ranges, the overlay under a VPC | `cloud-foundations` |
| Inspection and visibility | flow logs, traffic mirroring, ingress routing, a gateway load balancer, a central inspection VPC | `cloud-foundations` |
| Transit at scale | hub-and-spoke with several route tables, segmentation, central egress, two regions, the Azure hub-and-spoke way | `cloud-foundations` |
| VPN and private circuits | two VPN tunnels, failover timing, a private circuit with Virtual Local Area Networks (VLANs) and BGP, a VPN backup, steering between circuits | transit, and the IPsec and BGP policy modules |
| Hybrid DNS and private access | the VPC resolver, private zones, split horizon, forwarding both ways, private endpoints | `cloud-foundations`, `basics-dns` |
| Two clouds and a data center | cloud to cloud, a path-MTU black hole, the whole network as code, a final incident | VPN and DNS modules |

Each module has a reading first, labs on one topology, a troubleshooting lab with tickets, and a check-in.

```show
title: "Which module needs which"
text: "Simulated: the seven modules of the Cloud networking area, linked by the \"Needs first\" column of the table above. Each step lights up what a module builds on."
simplifies: "Prerequisites from other areas (Linux, NAT, ACLs, VRFs, BGP, IPsec, DNS) are left out; the arrows are only the ones inside this area."
stage:
  nodes:
    fnd: {at: [80, 220], kind: cloud, label: "cloud-foundations"}
    des: {at: [400, 40], kind: cloud, label: "designing a network"}
    ins: {at: [400, 160], kind: cloud, label: "inspection"}
    trn: {at: [400, 280], kind: cloud, label: "transit at scale"}
    dns: {at: [400, 400], kind: cloud, label: "hybrid DNS"}
    vpn: {at: [680, 280], kind: cloud, label: "VPN and circuits"}
    mc: {at: [930, 340], kind: cloud, label: "two clouds and a DC"}
  links: [fnd-des, fnd-ins, fnd-trn, fnd-dns, trn-vpn, vpn-mc, dns-mc]
simulate:
  - caption: "This module comes first. Every construct it builds by hand is what the next four modules ask for through the API."
    send: [{from: fnd, to: des, label: constructs, color: "#1c7ed6"}, {from: fnd, to: ins, label: constructs, color: "#1c7ed6"}, {from: fnd, to: trn, label: constructs, color: "#1c7ed6"}, {from: fnd, to: dns, label: constructs, color: "#1c7ed6"}]
  - caption: "VPN and private circuits builds on transit at scale, as the table's Needs first column says, and on the IPsec and BGP policy modules from Networking."
    send: [{from: trn, to: vpn, label: the hub, color: "#e8590c"}]
  - caption: "The last module joins two clouds and a data center, so it needs both the VPN and the DNS modules."
    send: [{from: vpn, to: mc, label: tunnels, color: "#2b8a3e"}, {from: dns, to: mc, label: resolvers, color: "#2b8a3e"}]
```

```quiz
question: "You want to start on the VPN and private circuits module. Which module of this area must come before it?"
choices:
  - text: "Hybrid DNS and private access"
    why: "DNS is needed by the two-cloud module at the end, not by the VPN module."
  - text: "Transit at scale, plus the IPsec and BGP policy modules from Networking"
    correct: true
    why: "The table's \"Needs first\" column lists transit and the IPsec and BGP policy modules."
  - text: "None: every module needs only cloud-foundations"
    why: "Four modules need only this one, but the VPN module and the two-cloud module need more."
```

## How this module builds a cloud: by hand

Your lab has no fleet of physical hosts running VMs, so each VPC's software-defined networking (SDN) is collapsed into one
node: a **VPC router**. `vrouter` in `platform-cloud-vpc` is a Linux box with one port per VM network
interface; `vpca`, `vpcb` and `vpcc` in `platform-cloud-connect` are FRR routers.

Collapsing the fleet onto
one router trades away physical-network encapsulation and multi-host scaling, but it buys you complete
transparency: every routing table, address translation, and firewall rule that a cloud hides inside host
switches sits in plain Linux and FRR tables you can inspect with standard commands. Each cloud construct
becomes a piece of Linux or FRR you configure yourself, and can read back. You don't need to know the terms in the
middle column yet: the lab named beside each one teaches them.

| Construct | Built with | Where you build it |
|---|---|---|
| subnet with no layer 2 | a `/32` route per VM, `.1` on every VM port, proxy Address Resolution Protocol (ARP) | `platform-cloud-vpc-no-layer2` |
| source/destination check | an nftables rule: a port may send only from its assigned addresses | `platform-cloud-vpc-no-layer2` |
| route table, association | an `ip route` table per route table, an `ip rule iif` per subnet port | `platform-cloud-vpc-route-tables` |
| internet gateway, elastic IP | one-to-one NAT on the `igw` node, an nftables map | `platform-cloud-vpc-route-tables` |
| NAT gateway | source NAT on a node in a public subnet | `platform-cloud-vpc-nat-gateway` |
| security group | a stateful nftables chain on the VM's port, groups as sets of addresses | `platform-cloud-vpc-security-groups` |
| network ACL | stateless numbered nftables rules per subnet | `platform-cloud-vpc-network-acls` |
| load balancer | HAProxy (layer 7), destination NAT (layer 4) | `platform-cloud-vpc-load-balancers` |
| route more specific than the local route | an `ip route` in the subnet's table toward an appliance node, and an `ip rule` read before the local route | `platform-cloud-vpc-middlebox` |
| peering connection | static routes on both VPC routers, a non-transitive filter | `platform-cloud-connect-peering` |
| transit gateway route tables | Linux VRFs on the `tgw` node, FRR route leaking | `platform-cloud-connect-transit` |
| site-to-site VPN | strongSwan IKEv2, an interface of Linux's IPsec engine (transform, XFRM), BGP | `platform-cloud-connect-hybrid-vpn` |

```show
title: "What the VPC router decides, in the order it decides"
text: "Simulated: a packet from a VM in a private subnet to the Internet, and the piece of Linux on vrouter that makes each decision."
simplifies: "The NAT gateway and internet gateway steps are one line each; platform-cloud-vpc-nat-gateway takes them apart."
stage:
  nodes:
    vm: {at: [80, 200], kind: host, label: "app1 (private subnet)"}
    vr: {at: [380, 200], kind: router, label: "vrouter: the VPC's SDN"}
    nat: {at: [380, 40], kind: host, label: "natgw"}
    igw: {at: [680, 200], kind: router, label: "igw"}
    net: {at: [960, 200], kind: cloud, label: "the Internet"}
  links: [vm-vr, vr-nat, vr-igw, igw-net]
tables:
  "decisions on vrouter":
    columns: [construct, "Linux piece", says]
    rows: []
simulate:
  - caption: "The packet comes in on app1's port. First the source/destination check: is 10.20.2.10 an address the cloud gave this port?"
    send: [{from: vm, to: vr, label: "to 203.0.113.10", color: "#e8590c"}]
    tables: {"decisions on vrouter": {set: [["source/destination check", "nft prerouting", "yes, pass"]]}}
  - caption: "Which route table does this subnet use? An ip rule for app1's port names rt-private."
    tables: {"decisions on vrouter": {set: [["route table association", "ip rule iif", "rt-private"]]}}
  - caption: "Which route wins? rt-private's default route points at the NAT gateway."
    send: [{from: vr, to: nat, label: "to the NAT gateway", color: "#e8590c"}]
    tables: {"decisions on vrouter": {set: [["route table", "ip route table rt-private", "default via natgw"]]}}
  - caption: "The NAT gateway sends it back translated, and the public subnet's table sends it to the internet gateway, which swaps in an elastic IP."
    send: [{path: [nat, vr, igw, net], label: "from the NAT gateway's elastic IP", color: "#e8590c"}]
    tables: {"decisions on vrouter": {set: [["route table (public)", "ip route table rt-public", "default via igw"]]}}
```

Building it by hand is slower than clicking, and that is the point: when a later lab's packet is dropped, you
know which of these pieces dropped it.

```quiz
question: "In `platform-cloud-vpc`, which piece of Linux stands in for a security group?"
choices:
  - text: "An `ip rule` per subnet port"
    why: "That models a route table association, not a filter."
  - text: "Stateless numbered nftables rules per subnet"
    why: "That is the network ACL model; a security group is stateful."
  - text: "A stateful nftables chain on the VM's port, with each group as a set of addresses"
    correct: true
    why: "Stateful like a real security group, and attached to the interface (the VM's port), not the subnet."
```

## How the later modules build a cloud: through the API

From "Designing a cloud network" on, you write OpenTofu code with the real AWS provider, exactly as you
would against AWS, and a mock of the AWS API in your lab answers it. Three programs share the lab's
management network:

```mermaid
flowchart LR
  C["ctl<br/>tofu plan / apply<br/>hashicorp/aws provider"] -->|"AWS API calls"| M["api: moto<br/>stores VPCs, subnets,<br/>routes, groups"]
  S["api: cloudsync<br/>reconciler"] -->|"Describe… calls"| M
  S -->|"desired state per node"| A["agent on each VPC router<br/>and gateway"]
  A -->|"ip, nft, vtysh"| D["the lab's data plane"]
```


| Program | Runs on | Does |
|---|---|---|
| OpenTofu with the `hashicorp/aws` provider | `ctl` | plans and applies your code; its provider block points every AWS endpoint at `api` |
| moto in server mode | `api` | answers the AWS API and stores the objects (VPCs, subnets, routes, groups, …); moves no packets |
| `cloudsync`, a reconciler, and an agent on each lab node | `api`, and every VPC router and gateway | reads moto's objects with ordinary `Describe…` API calls, works out what each node must hold, and the node's agent applies it with `ip`, `nft` and `vtysh`, writing every command to a log |

moto is an open-source (Apache-2.0) project that mocks AWS services; its server mode answers the AWS API over
Hypertext Transfer Protocol (HTTP), so any AWS client, OpenTofu included, can talk to it. It only stores
what you asked for. Without `cloudsync` your `tofu apply` would succeed and no packet would go anywhere new,
which is a good way to remember what an API is (moto documentation, "Server mode").

The provider block lists each AWS service it uses in an `endpoints {}` block, each pointing at `http://api:5000`.
The image also sets the environment variable `AWS_ENDPOINT_URL` to that address, which the AWS provider uses for
every service without an endpoint of its own. Any AWS service the block doesn't list therefore still reaches the lab's
`api` node (Terraform AWS provider, "Custom service endpoints").

```show
title: "tofu apply, from the API call to a Linux command"
text: "Simulated: an aws_route in your OpenTofu code, followed through the lab's three programs to the VPC router."
simplifies: "One route and one VPC router. cloudsync's loop runs about once a second; here it is one step."
stage:
  nodes:
    ctl: {at: [80, 80], icon: "⌨", label: "ctl: tofu apply"}
    api: {at: [400, 80], kind: cloud, label: "api: moto"}
    sync: {at: [720, 80], kind: router, label: "api: cloudsync"}
    vr: {at: [720, 280], kind: router, label: "VPC router: agent"}
  links: [ctl-api, api-sync, sync-vr]
tables:
  "the route, at each step":
    columns: [where, form]
    rows: []
simulate:
  - caption: "OpenTofu's AWS provider sends the API call AWS would get: CreateRoute for rt-private, destination 0.0.0.0/0, target the NAT gateway's id."
    send: [{from: ctl, to: api, label: "CreateRoute", color: "#1c7ed6"}]
    tables: {"the route, at each step": {set: [["your code", "aws_route.private_default"], ["moto", "a route in rtb-…, stored"]]}}
  - caption: "cloudsync calls DescribeRouteTables like any AWS client, sees a route it hasn't applied, and works out the Linux for it."
    send: [{from: sync, to: api, label: "DescribeRouteTables", color: "#1c7ed6"}, {from: api, to: sync, label: "routes", color: "#1c7ed6", at: 0.6}]
    tables: {"the route, at each step": {set: [["cloudsync", "rt-private needs default via natgw"]]}}
  - caption: "The VPC router's agent fetches its desired state, runs the one command that differs, and logs it. Now a packet would follow the route."
    send: [{from: sync, to: vr, label: "desired state", color: "#2b8a3e"}]
    tables: {"the route, at each step": {set: [["the VPC router", "ip route replace default via … table rt-private"]]}}
  - caption: "Run it twice and nothing happens the second time: the router already matches. A reconciler only ever applies the difference."
```

Three things differ from a real cloud, and the labs say so where it matters:

- **Your lab's nodes are fixed.** containerlab can't start a VM because OpenTofu asked for one. Each lab
  creates one instance in moto per VM node at start, tagged with the node's name, and your code refers to
  those instances instead of launching new ones.
- **moto doesn't have everything.** Where it has no API for a construct, the lab builds that part itself and
  the workbook says this is where the API stops. The private-circuit labs are the biggest case: the
  provider's side of each circuit is built by the lab, and you configure the customer routers in FRR, which is
  what a network engineer does on a real circuit anyway.
- **AWS only.** moto mocks AWS. The Azure-style labs (a hub virtual network with an appliance, the Azure side
  of the two-cloud network) are built by hand in FRR and Linux, as in this module, and labeled as such.

Nothing in any of this reaches the Internet. The provider comes from a mirror inside the image, every endpoint
points at `api`, and the provider is told not to look up credentials, account ids, regions or instance
metadata at AWS.

## Where the model stops

A lab can show you what a packet does. It can't show you everything a provider decides. Not modeled, in any
lab of this area:

| Not modeled | What you'd see in a real cloud |
|---|---|
| permissions (Identity and Access Management, IAM) | an API call refused for a missing permission, which the console shows as an error, not a dropped packet |
| quotas and service limits | an API call refused when an account reaches a limit, such as routes per table (one prefix limit in `platform-cloud-connect-hybrid-vpn` is the exception) |
| prices | traffic and gateway charges, which change real designs (central NAT against one per zone, for example) |
| real distance | latency between zones and regions; a lab adds delay only where you set it |
| the provider's own hosts | how the virtual switch and mapping service really work, which providers mostly don't publish; one reading in "Designing a cloud network" covers what they have published |
| accounts as boundaries | separate owners, billing and permissions per account; a lab's "other team's VPC" is just another node |

So when a lab's result surprises you, ask first whether the surprise is in something the lab models. A route
table decision is modeled faithfully; a timing is only as real as the delay the lab gives it.

```show
title: "Modeled or not: where a failure shows up"
text: "Simulated: three changes that fail in a real cloud, and where each failure would appear. Only the first one is something these labs can show."
simplifies: "The API and the data plane are one box each, and the two refusals are shown as AWS would report them."
stage:
  nodes:
    you: {at: [80, 160], icon: "👤", label: "you"}
    api: {at: [400, 160], kind: cloud, label: "API"}
    net: {at: [720, 160], kind: router, label: "data plane"}
  links: [you-api, api-net]
simulate:
  - caption: "A route to the wrong target: the API accepts it, the data plane follows it, and packets go the wrong way. Modeled: you can find it with ip route and a capture."
    send: [{path: [you, api, net], label: "route, wrong target", color: "#e8590c"}]
  - caption: "A call without permission: the API refuses it before anything is stored. Not modeled: moto accepts every call."
    send: [{from: you, to: api, label: "CreateRoute", color: "#c92a2a", drop: "AccessDenied (real AWS)"}]
  - caption: "A table already full: the API refuses the route. Not modeled, apart from the one prefix limit in the VPN lab."
    send: [{from: you, to: api, label: "CreateRoute", color: "#c92a2a", drop: "limit reached (real AWS)"}]
```

```quiz
question: "A teammate's OpenTofu code adds a route that real AWS would refuse for lack of an IAM permission. What happens in a lab of this area?"
choices:
  - text: "The lab refuses it with AccessDenied, as AWS would"
    why: "Permissions aren't modeled: moto accepts every call."
  - text: "moto accepts it, and the route takes effect; the missing permission shows up only in a real account"
    correct: true
    why: "Permissions are in the \"Not modeled\" table. The lab shows what the packet does, not what the provider would allow."
  - text: "The route is stored but cloudsync refuses to apply it"
    why: "cloudsync applies what moto stores; it doesn't check permissions either."
```

## One construct, three names

The labs use AWS's names. The other two clouds solve the same problems with constructs that are similar but
rarely the same, and the comparison table at the end of every lab says how. As a first map:

| What it does | AWS | Azure | Google Cloud |
|---|---|---|---|
| your private network | VPC | virtual network (VNet) | VPC network (global) |
| a piece of it | subnet (in one zone) | subnet (regional) | subnet (regional) |
| routes | route table, associated per subnet | system routes, plus a route table of user-defined routes per subnet | routes of the whole VPC network |
| firewall on a VM's interface | security group | network security group (NSG) | VPC firewall rule, targeted by tag or service account |
| stateless subnet filter | network ACL | (no separate construct; NSGs can be on a subnet) | (no separate construct) |
| join two networks | VPC peering | virtual network peering | VPC Network Peering |
| a hub for many networks | transit gateway | hub virtual network, or Virtual WAN (a managed wide area network, WAN) | Network Connectivity Center |
| VPN to a data center | Site-to-Site VPN | VPN Gateway | Cloud VPN |
| private circuit | Direct Connect | ExpressRoute | Cloud Interconnect |
| DNS between cloud and data center | Route 53 Resolver endpoints and rules | DNS Private Resolver | Cloud DNS forwarding and peering zones |

Read the rows as "solves the same problem", not "is the same thing". A Google Cloud VPC network spanning
regions and an AWS VPC living in one region change how you design, even though both are "the network".

Those differences are in how each provider scopes its networks and firewalls:

- **AWS** scopes a VPC to one region and provides two firewall layers: stateful security groups per interface and stateless network access control lists (ACLs) per subnet, which AWS describes as an additional layer of defense.
- **Azure** uses one kind of filter, the network security group, which you can associate with a subnet, a network interface, or both.
- **Google Cloud** VPC networks are global resources while subnets are regional, so one VPC network can span regions.

The filters show the difference best. Follow one inbound packet to a VM in each cloud:

```show
title: "One inbound packet, three clouds' filters"
text: "Simulated: a client sends TCP 443 to a VM in AWS, in Azure and in Google Cloud. Each cloud checks it at different places, with different rules."
simplifies: "One VM per cloud; each filter is one box in the path, though each is really software on the VM's host. Rule contents are examples."
stage:
  nodes:
    c1: {at: [60, 60], kind: host, label: "AWS client"}
    nacl: {at: [330, 60], kind: switch, label: "AWS network ACL"}
    sg: {at: [600, 60], kind: switch, label: "AWS security group"}
    v1: {at: [900, 60], kind: host, label: "AWS VM"}
    c2: {at: [60, 240], kind: host, label: "Azure client"}
    snsg: {at: [330, 240], kind: switch, label: "subnet NSG"}
    nnsg: {at: [600, 240], kind: switch, label: "NIC NSG"}
    v2: {at: [900, 240], kind: host, label: "Azure VM"}
    c3: {at: [60, 420], kind: host, label: "Google Cloud client"}
    fw: {at: [470, 420], kind: switch, label: "VPC firewall rules"}
    v3: {at: [900, 420], kind: host, label: "Google Cloud VM"}
  links: [c1-nacl, nacl-sg, sg-v1, c2-snsg, snsg-nnsg, nnsg-v2, c3-fw, fw-v3]
simulate:
  - caption: "AWS: the subnet's network ACL checks it first. It is stateless, so the reply will need a rule of its own on the way out."
    send: [{from: c1, to: nacl, label: TCP 443, color: "#e8590c"}]
  - caption: "Then the VM interface's security group, which is stateful: once it allows the request, the reply is allowed automatically."
    send: [{path: [nacl, sg, v1], label: TCP 443, color: "#2b8a3e"}]
  - caption: "Azure: a network security group on the subnet is checked first, then one on the network interface. Both must allow the packet."
    send: [{path: [c2, snsg, nnsg, v2], label: TCP 443, color: "#2b8a3e"}]
  - caption: "Google Cloud: one set of stateful firewall rules for the whole VPC network, aimed at this VM by tag or service account. With no matching allow, the implied rule denies all ingress."
    send: [{path: [c3, fw, v3], label: TCP 443, color: "#2b8a3e"}]
```

```quiz
question: "Which construct in the table has no separate equivalent in Azure or Google Cloud?"
choices:
  - text: "The security group"
    why: "Azure has network security groups and Google Cloud has VPC firewall rules for the same job."
  - text: "The stateless subnet filter, AWS's network ACL"
    correct: true
    why: "Neither has a separate stateless subnet filter: Azure puts its stateful NSGs on subnets too, and Google Cloud has only its network-wide firewall rules."
  - text: "The private circuit"
    why: "Azure has ExpressRoute and Google Cloud has Cloud Interconnect."
```

## Summary

- A cloud network is a set of objects you create through an API, plus the provider's software that programs every host to obey them.
- The control plane is the API and what it stores; the data plane is the software switch on each host. A stored route moves no packet until a host holds it.
- This module builds each construct by hand in Linux and FRR, with one router node standing in for the software spread over a real provider's hosts.
- The later modules send real OpenTofu code to a mock of the AWS API. The mock only stores objects; a reconciler and an agent on each node turn them into Linux commands.
- A reconciler compares the desired state with the actual state and applies only the difference, so a missed update is corrected on the next pass.
- The labs model what a packet does. They don't model permissions, most quotas, prices, real distance or the provider's own hosts.
- AWS, Azure and Google Cloud solve the same problems with constructs that are similar but rarely identical, so a comparison table shows the same job, not the same thing.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Control plane | the part that decides: in a cloud, the API and the software behind it | Concepts for this lesson |
| Data plane | the part that forwards: the software switch on every host | Concepts for this lesson |
| Construct | one kind of object in the API, such as a subnet, a route table or a security group | Concepts for this lesson |
| Model | what PYITE builds to stand in for a construct | Concepts for this lesson |
| Mock API | a program that answers a provider's API calls and stores the objects, but runs no real service | Concepts for this lesson |
| Reconciler | a program that makes the actual state match the desired state, over and over | Concepts for this lesson |
| Desired state | what is stored: the objects you asked for | Concepts for this lesson |
| Actual state | what is there now, on the nodes that forward packets | Concepts for this lesson |
| VPC router | the one node that stands in for a VPC's software-defined network in these labs | How this module builds a cloud: by hand |
| moto | the open-source mock of the AWS API that the later modules use | How the later modules build a cloud: through the API |

## Check your understanding

1. You add a route through the API and `tofu apply` says it succeeded, but packets don't follow it. Which
   half of the cloud has the route, and which half doesn't yet?

   <details class="deeper"><summary>Answer</summary>

   The control plane (the API) stores it; the data plane (the hosts, here the VPC router) doesn't hold it
   yet. In the later labs that is `cloudsync`'s job; its log shows whether it ran the command.

   </details>

2. moto answers `CreateVpc` and stores the VPC. What else has to happen before a VM in that VPC can ping
   anything?

   <details class="deeper"><summary>Answer</summary>

   Something has to build the data plane: addresses and routes on the lab nodes. moto moves no packets.

   </details>

3. In `platform-cloud-vpc`, which piece of Linux stands in for a subnet's route table association?

   <details class="deeper"><summary>Answer</summary>

   An `ip rule` that matches the VM's port (`iif`) and names a routing table (`lookup rt-public`).

   </details>

4. A lab shows a failover that takes 1 second between two "zones". Can you expect the same in a real
   cloud?

   <details class="deeper"><summary>Answer</summary>

   Not from the lab alone: zones in a lab are separate nodes with no real distance between them. The
   mechanism is real; the timing depends on what the lab models.

   </details>

```quiz
question: "In the later modules, what does moto do with your `tofu apply`?"
choices:
  - text: "It answers the AWS API calls and stores the objects; it moves no packets"
    correct: true
    why: "moto mocks the API. cloudsync and the node agents build the Linux that makes packets follow those objects."
  - text: "It starts containers for the VMs your code asks for"
    why: "The lab's nodes are fixed; each lab creates one instance in moto per existing VM node."
  - text: "It forwards your calls to AWS when it doesn't know them"
    why: "Nothing in the lab reaches the Internet; moto's passthrough features stay off."
```

## Where you'll see this

- `platform-reading-cloud`: the constructs of all three clouds in depth, the reading every lab of this
  module leans on.
- `platform-cloud-vpc` and `platform-cloud-connect`: every construct in the first table, built by hand.
- `platform-cloud-troubleshooting`: four tickets that make you read those constructs back.
- `auto-opentofu`: the OpenTofu the later modules are written in.

## Reference

- [Amazon VPC User Guide, *How Amazon VPC works*](https://docs.aws.amazon.com/vpc/latest/userguide/how-it-works.html); [*Subnet route tables*](https://docs.aws.amazon.com/vpc/latest/userguide/subnet-route-tables.html)
- [Microsoft Learn, *Virtual network traffic routing*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-networks-udr-overview); [*How network security groups filter network traffic*](https://learn.microsoft.com/en-us/azure/virtual-network/network-security-group-how-it-works) (subnet NSG first inbound, then the interface's)
- [Amazon VPC User Guide, *Control subnet traffic with network access control lists*](https://docs.aws.amazon.com/vpc/latest/userguide/vpc-network-acls.html) (stateless, per subnet) and [*Security groups*](https://docs.aws.amazon.com/vpc/latest/userguide/vpc-security-groups.html) (stateful, per network interface)
- [Google Cloud, *VPC networks*](https://docs.cloud.google.com/vpc/docs/vpc); [*Routes*](https://docs.cloud.google.com/vpc/docs/routes); [*VPC firewall rules*](https://docs.cloud.google.com/firewall/docs/firewalls) (stateful, network-wide, targeted by tag or service account, implied deny ingress)
- [moto documentation, *Server mode*](https://docs.getmoto.org/en/latest/docs/server_mode.html); [moto on PyPI](https://pypi.org/project/moto/) (Apache-2.0)
- [Terraform AWS provider, *Custom service endpoints*](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/guides/custom-service-endpoints)
- Dalton et al., [*Andromeda: Performance, Isolation, and Velocity at Scale in Cloud Network Virtualization*](https://www.usenix.org/conference/nsdi18/presentation/dalton), 15th Symposium on Networked Systems Design and Implementation, April 2018
- AWS, [*The Security Design of the AWS Nitro System*](https://docs.aws.amazon.com/whitepapers/latest/security-design-of-aws-nitro-system/the-components-of-the-nitro-system.html) (Nitro Card for VPC, Dom0 and the C5 transition); Firestone et al., [*Azure Accelerated Networking: SmartNICs in the Public Cloud*](https://www.usenix.org/conference/nsdi18/presentation/firestone), 15th Symposium on Networked Systems Design and Implementation, 2018 (FPGA-based SmartNICs); Jeff Barr, [*EC2-Classic Networking is Retiring – Here's How to Prepare*](https://aws.amazon.com/blogs/aws/ec2-classic-is-retiring-heres-how-to-prepare/) (2006 flat network, replaced by Amazon VPC, retirement complete per the August 2023 update), AWS News Blog, 28 July 2021
- [Kubernetes Documentation, *Controllers*](https://kubernetes.io/docs/concepts/architecture/controller/) (desired state and control loops)
- [Amazon VPC User Guide, *Compare security groups and network ACLs*](https://docs.aws.amazon.com/vpc/latest/userguide/infrastructure-security.html#VPC_Security_Comparison) (two filter layers, additional layer of defense)
- AWS, [*Amazon VPC User Guide*, "Default VPCs"](https://docs.aws.amazon.com/vpc/latest/userguide/default-vpc.html): a default VPC in each AWS Region, with a public subnet per Availability Zone and an internet gateway (Introduction)
- Microsoft Learn, [*What is Azure Virtual Network?*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-networks-overview): "the fundamental building block for your private network in Azure" (Introduction)
- Google Cloud, [*VPC networks*](https://docs.cloud.google.com/vpc/docs/vpc), "Default network": each new project starts with a default network unless disabled (Introduction)
- Jeff Barr, [*Amazon EC2 Beta*](https://aws.amazon.com/blogs/aws/amazon_ec2_beta/), AWS News Blog, 25 August 2006 (limited beta; built on the Xen virtual machine monitor)
- Werner Vogels, [*Farewell EC2-Classic, it's been swell*](https://www.allthingsdistributed.com/2023/09/farewell-ec2-classic.html), All Things Distributed, 1 September 2023 (the 2006 flat 10.0.0.0/8 network shared with other customers; security groups and public addresses at launch; VPC by 2013; last Classic instance shut down 15 August 2023)
- Jeff Barr, [*Introducing Amazon Virtual Private Cloud (VPC)*](https://aws.amazon.com/blogs/aws/introducing-amazon-virtual-private-cloud-vpc/), AWS News Blog, 25 August 2009 (limited beta; IPsec VPN to the customer's network; internet-bound traffic sent across that VPN; no internet-facing addresses; security groups not supported at first; VPN requirements)
- Jeff Barr, [*A New Approach to Amazon EC2 Networking*](https://aws.amazon.com/blogs/aws/new-approach-amazon-ec2-networking/), AWS News Blog, 14 March 2011 (route tables, internet gateway, network ACLs, security groups with outbound rules in a VPC, Elastic IP addresses, NAT instances, VPCs without a VPN)
- Amin Vahdat, [*Enter the Andromeda zone - Google Cloud Platform's latest networking stack*](https://cloudplatform.googleblog.com/2014/04/enter-andromeda-zone-google-cloud-platforms-latest-networking-stack.html), Google Cloud Platform Blog, 2 April 2014 (Andromeda in us-central1-b and europe-west1-a, all zones to follow; presented at the Open Network Summit)
- Daniel Firestone (Microsoft), [*VFP: A Virtual Switch Platform for Host SDN in the Public Cloud*](https://www.usenix.org/conference/nsdi17/technical-sessions/presentation/firestone), 14th Symposium on Networked Systems Design and Implementation, Boston, March 2017 (abstract: deployed on more than 1 million hosts for over 4 years)
- AWS, [*The Security Design of the AWS Nitro System: The components of the Nitro System*](https://docs.aws.amazon.com/whitepapers/latest/security-design-of-aws-nitro-system/the-components-of-the-nitro-system.html) (Nitro Card hardware designed by Annapurna Labs, acquired by Amazon in 2015)
- AWS, [*The Security Design of the AWS Nitro System: The Nitro System journey*](https://docs.aws.amazon.com/whitepapers/latest/security-design-of-aws-nitro-system/the-nitro-system-journey.html) (Dom0 no longer needed, starting with the C5 instance type in 2017)
