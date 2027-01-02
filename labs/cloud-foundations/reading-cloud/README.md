# Public cloud networking: AWS, Azure, Google Cloud

## Introduction

**From inside a virtual machine.** When you start a virtual machine in a public cloud, it gets an `eth0`, an Internet Protocol (IP) address, a default route and a Domain Name System (DNS) server, and from inside it looks like any Linux host from `hostnet-linux-stack`.

**Beyond the interface.** Everything beyond that interface is different. There is no switch you can log in to, no Spanning Tree, no broadcast domain, and the "router" at `.1` is a fiction maintained by the cloud's software. The rules that decide where a packet goes and whether it is allowed live in objects you configure through an Application Programming Interface (API): route tables, security groups, network access control lists, gateways.

**What this reading covers.** This reading explains those objects for the three largest clouds: Amazon Web Services (AWS), Microsoft Azure and Google Cloud. They share one design idea and differ in a dozen details that cause real outages when people move between them. PYITE can't run a cloud inside its virtual machine, so this is a reading; the facts come from each provider's official documentation, named in the Reference list, and the commands are described rather than their output pasted.

**Where it came from.** The cloud primer, `platform-cloud-primer`, tells how cloud networks began:
the flat network Amazon Elastic Compute Cloud (EC2) launched with in 2006, Amazon Virtual Private Cloud (VPC) in 2009, and the route
tables, gateways and filters of 2011. This reading doesn't tell that story again. Where one construct's own
history helps, a "Going deeper" fold in the section that teaches it gives it.

**Where this lesson fits.** This is the second lesson of the `cloud-foundations` module, after
`platform-cloud-primer`. Every lab of the series `platform-cloud-vpc` (from `platform-cloud-vpc-no-layer2`
on) and `platform-cloud-connect` leans on it, and so does the module's last lab,
`platform-cloud-troubleshooting`.

## Before you start

This reading compares cloud constructs with things you have already met in Linux and on routers. It assumes:

- **The cloud primer of this module:** the split between the API that stores objects and the software that forwards packets.
- **The Linux stack and namespaces lessons:** interfaces, addresses, routes, a Linux bridge that learns hardware addresses, and how broadcasts find a neighbor.
- **The address translation and access list lessons:** source and destination address translation, connection tracking, and the difference between a stateless list and a stateful filter.
- **The Border Gateway Protocol (BGP) module:** sessions between two networks, prefixes and route preference. Only the parts on routes from a data center need it.

## Concepts for this lesson

- **The virtual network.** AWS calls it a Virtual Private Cloud (VPC), Azure a virtual network (VNet), and Google Cloud also a VPC network. It is a private address space you choose (for example `10.20.0.0/16`), owned by your account, isolated from every other customer.
- **Subnets.** You carve the address space into subnets. Where a subnet lives differs: an AWS subnet sits in one Availability Zone (one data center group), an Azure subnet spans the whole region, and a Google Cloud subnet is regional while the VPC network itself is *global*, spanning every region.
- **The network interface.** Each VM has one or more virtual network interfaces (AWS calls them elastic network interfaces; Azure, network interfaces; Google Cloud, network interfaces). Security rules, private addresses and public addresses attach to the interface, not to the VM.
- **The control plane is an API.** You never configure a box. You call the cloud's API (from the web console, the command-line interface (CLI), or Terraform), and the provider's software-defined networking (SDN) programs the hosts that run your VMs.
- **Reserved addresses.** The cloud keeps a few addresses in every subnet. AWS and Azure reserve five (the network address, `.1` for the gateway, `.2` and `.3` for DNS and future use, and the last address); Google Cloud reserves four (network, gateway `.1`, the second-to-last and the broadcast address). A `/28` subnet therefore gives you 11 usable addresses in AWS, not 14.

## A network with no layer 2

**The problem with physical Layer 2 at cloud scale.** In a traditional data center, you separate tenants with Institute of Electrical and Electronics Engineers (IEEE) 802.1Q Virtual Local Area Networks (VLANs), and switches learn where hosts live by flooding Address Resolution Protocol (ARP) broadcasts. Request for Comments (RFC) 7348 names three problems with that model at cloud scale:

- **Spanning Tree and the VLAN range** impose limits: a 12-bit VLAN ID allows fewer than 4,094 VLANs (Section 3.1).
- **Multi-tenant environments** outgrow that limit: 4,094 VLANs are often inadequate for the number of tenants a cloud provider might service (Section 3.2).
- **Switch tables** at the top of each rack are too small (Section 3.3).

**What the overlay design buys us — and what it costs.** Instead of extending Layer 2, public clouds run an all-Layer 3 physical underlay and build every customer's virtual network as a software-defined overlay on the hypervisor hosts. Because the cloud assigns every virtual machine's address, the host already knows where every destination lives without shouting on the wire.

That buys us millions of isolated networks with overlapping private ranges, zero broadcast noise, and per-packet security enforcement on every interface. The trade-off is that encapsulation consumes header bytes (affecting Maximum Transmission Unit (MTU) defaults), and any legacy clustering tool that relies on broadcast or ARP announcements stops working.

On a physical Local Area Network (LAN), or the Linux bridge from `hostnet-linux-namespaces`, hosts find each other by broadcasting Address Resolution Protocol (ARP) requests, and switches learn Media Access Control (MAC) addresses by watching traffic. A cloud network does neither. Each VM's virtual Network Interface Card (NIC) is a port on a software switch in the host's hypervisor (the AWS Nitro system, Azure's Virtual Filtering Platform, Google's Andromeda).

The provider already knows every VM's addresses, because it assigned them, so the host's software answers ARP itself and forwards each packet by looking up the destination address in a mapping service, then encapsulates it across the provider's physical network with the destination VM's host as the outer destination address.

<details class="deeper"><summary>Going deeper: how the three providers implement the host datapath</summary>

Running overlay encapsulation, stateful filtering, and routing on every server means choosing where that work runs. The three big providers chose differently.

- **AWS Nitro System** moved device functions that early Elastic Compute Cloud (EC2) hosts ran in a privileged domain (Dom0) onto dedicated cards. The Nitro Card for VPC has its own system on a chip with purpose-built firmware, connects over Peripheral Component Interconnect Express (PCIe), and on recent versions encrypts VPC traffic to other Nitro-equipped hosts. Its hardware is designed by Annapurna Labs, which Amazon acquired in 2015 ([AWS, Nitro whitepaper](https://docs.aws.amazon.com/whitepapers/latest/security-design-of-aws-nitro-system/the-components-of-the-nitro-system.html)).
- **Azure Virtual Filtering Platform (VFP)** is a programmable host virtual switch designed so that multiple independent network controllers can program policy for a VM's virtual network interface; later, Azure SmartNICs based on field-programmable gate arrays (FPGAs) offloaded host networking to hardware.
- **Google Andromeda** forwards packets on an operating-system-bypass fast path and runs CPU-intensive, higher-latency work on coprocessor threads, which lets features grow without slowing the fast path.

**The host data planes.** When VFP and Andromeda were first presented is told in the cloud primer, `platform-cloud-primer`, in its fold on how real cloud hosts run the data plane.

</details>

```mermaid
flowchart LR
  VMA["VM A<br/>10.20.1.10"] --> HA["host A<br/>virtual switch"]
  HA -->|"lookup: 10.20.2.20<br/>lives on host B"| MAP["mapping service<br/>(control plane)"]
  HA -->|"encapsulated across<br/>provider network"| HB["host B<br/>virtual switch"]
  HB --> VMB["VM B<br/>10.20.2.20"]
```

The analogy: a physical LAN is a village where you shout a name and the right person answers. A cloud network is a postal system with a perfect address book; nobody shouts, and shouting does nothing.

```show
title: No ARP on the wire, just a lookup
text: VM A (10.20.1.10) on host A sends a packet with destination VM B (10.20.2.20) on host B in the same cloud network.
simplifies: The provider's network is one link between the hosts; the mapping service is one box.
stage:
  nodes:
    vma: {at: [100, 340], kind: host, label: VM A 10.20.1.10}
    ha: {at: [350, 220], kind: switch, label: host A virtual switch}
    map: {at: [500, 60], kind: router, label: mapping service}
    hb: {at: [650, 220], kind: switch, label: host B virtual switch}
    vmb: {at: [900, 340], kind: host, label: VM B 10.20.2.20}
  links: [vma-ha, ha-map, ha-hb, hb-vmb]
simulate:
  - caption: VM A sends an ARP request for its gateway. The host's virtual switch answers it itself; the broadcast never leaves host A.
    send: [{from: vma, to: ha, label: ARP who-has gateway, color: "#1c7ed6"}, {from: ha, to: vma, label: ARP reply (host answers), color: "#c2255c", at: 0.5}]
  - caption: VM A's packet arrives with destination address 10.20.2.20. Host A asks the mapping service which host holds that address.
    send: [{from: ha, to: map, label: "where is 10.20.2.20?", color: "#1c7ed6"}, {from: map, to: ha, label: host B, color: "#1c7ed6", at: 0.5}]
  - caption: Host A encapsulates the packet and sends it across the provider network with host B as outer destination; host B delivers it. Nobody shouted.
    send: [{path: [vma, ha, hb, vmb], label: "dst 10.20.2.20", color: "#e8590c"}]
```

That has consequences you must design around:

- **No broadcast and no multicast.** Azure's documentation states plainly that VNets don't support broadcast or multicast; Google Cloud is the same; AWS offers multicast only through a Transit Gateway feature. Discovery protocols that rely on broadcast don't work.
- **No address takeover by gratuitous ARP.** On-premises high-availability pairs (Virtual Router Redundancy Protocol (VRRP), `keepalived`) move a shared address by announcing it with a gratuitous ARP. In a cloud, the mapping service ignores that announcement. You move a secondary address through the API instead, or put the pair behind a load balancer.
- **Anti-spoofing by default.** The host drops packets whose source address isn't one assigned to the interface. A VM acting as a router or Network Address Translation (NAT) box needs that check turned off: "source/destination check" in AWS, "IP forwarding" on the Azure network interface, "can IP forward" on a Google Cloud VM.
- **Every subnet looks like a point-to-point link to the gateway.** Even traffic between two VMs on the same subnet passes through the host's virtual switch and its security rules. There is no way to bypass the cloud's filtering by staying "on the same LAN".

```show
title: A gratuitous ARP moves nothing in a cloud
text: Two firewall VMs share 10.20.1.5 with VRRP. fw1 fails and fw2 announces the address with a gratuitous ARP.
simplifies: The cloud network is drawn as one virtual switch backed by the mapping service.
stage:
  nodes:
    fw1: {at: [200, 100], kind: host, label: fw1 (failed)}
    fw2: {at: [200, 340], kind: host, label: fw2}
    sw: {at: [550, 220], kind: switch, label: cloud network}
    cli: {at: [900, 220], kind: host, label: client VM}
  links: [fw1-sw, fw2-sw, sw-cli]
simulate:
  - caption: fw2 sends a gratuitous ARP claiming 10.20.1.5. The cloud ignores it; the mapping service still says fw1's interface owns that address.
    send: [{from: fw2, to: sw, label: gratuitous ARP 10.20.1.5, color: "#1c7ed6", drop: mapping not changed, pdu: {proto: ARP reply, Sender IP: 10.20.1.5, Sender MAC: fw2, Target: broadcast}}]
  - caption: The client keeps sending with destination 10.20.1.5, and the cloud keeps delivering it on dead fw1's interface.
    send: [{from: cli, to: sw, label: "dst 10.20.1.5", color: "#e8590c"}, {from: sw, to: fw1, label: "dst 10.20.1.5", color: "#e8590c", drop: fw1 is down, at: 0.5}]
  - caption: The fix is an API call that moves the secondary address (or a route's next hop) to fw2's interface, or a load balancer health check.
    send: [{path: [cli, sw, fw2], label: "dst 10.20.1.5", color: "#2b8a3e"}]
```

```quiz
question: "Why can't you bypass a cloud's security rules by putting two VMs on the same subnet?"
choices:
  - text: "Every packet, even within a subnet, passes through the host's virtual switch and its rules"
    correct: true
    why: "Each subnet behaves like a point-to-point link to the gateway."
  - text: "You can; same-subnet traffic is switched directly"
    why: "There is no shared layer 2 segment to switch on."
  - text: "Because the subnet uses broadcast to find neighbors"
    why: "Clouds don't support broadcast at all."
```

```quiz
question: "A VM you deploy as a NAT box forwards nothing. What's the first setting to check?"
choices:
  - text: "The anti-spoofing check (source/destination check in AWS, IP forwarding on the Azure interface)"
    correct: true
    why: "The host drops packets whose source address isn't the interface's own, which is every forwarded packet."
  - text: "The VM's ARP table"
    why: "ARP is answered by the host and doesn't decide forwarding."
  - text: "Whether multicast is enabled"
    why: "NAT doesn't need multicast."
```

## Route tables

**Why cloud routing exists and how tie-breakers reflect each cloud's model.** In a physical network, routers exchange prefixes and forward hop by hop. In a cloud overlay, the host virtual switch decides a packet's next hop on the very first packet out of the VM, so each provider exposes a declarative route table API. Every cloud gives a virtual network a set of routes that always exist (a route for the network's own address space, so all subnets reach each other) and lets you add your own.

Each chooses the route by longest prefix match first (the most specific destination wins), as you'd expect from `ip route get`, but the tie-breakers and attachment points differ. For an identical destination:

- **AWS** prefers a static route over a propagated Border Gateway Protocol (BGP) route, one learned from a gateway instead of added by you.
- **Azure** prefers a user-defined route, then a BGP route, then a system route.
- **Google Cloud** attaches routes to the VPC network and, after the most specific destination, uses route priority.

Look closely at the table below when moving between providers: the same longest-prefix rule applies everywhere, but where you attach a table and which source wins a tie changes how you steer traffic through appliances or back to a data center. The table names some constructs early: NAT gateways come in "Getting to the internet", and peering, Transit Gateway and the private circuits (Direct Connect among them) in "Peering, transit and hybrid connections".

| | AWS | Azure | Google Cloud |
|---|---|---|---|
| Attached to | A subnet (each subnet has exactly one route table) | A subnet (a route table can serve many) | The whole VPC network; routes can be limited to VMs with a network tag |
| Built-in routes | `local` route for the VPC range | System routes: VNet range, `0.0.0.0/0` to Internet, some reserved ranges set to None | Subnet routes and a default route to the internet gateway |
| Your routes | Static routes, propagated routes from a Virtual Private Network (VPN) or Direct Connect | User-defined routes; routes learned with Border Gateway Protocol (BGP) from gateways | Custom static routes; dynamic routes via Cloud Router (BGP) |
| Tie-break after prefix length | Static over propagated | User-defined over BGP over system | Lower priority number wins |
| Next-hop types | Internet gateway, NAT gateway, network interface, peering, Transit Gateway, virtual private gateway | Virtual network gateway, VNet, Internet, virtual appliance (an IP address), None | Default internet gateway, instance, internal IP address, VPN tunnel, internal load balancer |
| Can a route pull traffic *inside* the network to an appliance? | Yes, since 2021: a route for a whole subnet's range (more specific than `local`) to a network interface, Gateway Load Balancer endpoint, NAT gateway or Network Firewall endpoint, or a new target for the `local` route itself | Yes: a user-defined route for the VNet range or a subnet range, next hop virtual appliance, overrides the system route | Not with a static route (it may not match or fit inside a subnet route); a policy-based route, evaluated before subnet routes, can send it to an internal passthrough load balancer |

<details class="deeper"><summary>Going deeper: Azure's "None" routes and AWS's overlap rules</summary>

Azure's system routes include next hop **None** for the private ranges `10.0.0.0/8`, `172.16.0.0/12` and `192.168.0.0/16` and the shared address space `100.64.0.0/10`, except where those ranges are part of the VNet's own address space. A packet whose destination matches a None route is dropped. Without them, a VM sending to an on-premises `10.x` address that has no specific route would match `0.0.0.0/0` and go to the internet; with them, it fails inside Azure, which is safer and easier to diagnose. A user-defined route or a BGP-learned route for the on-premises prefix replaces the None route, because it is either longer or wins the source tie-break.

AWS documents its full order for routes with the same prefix: static routes (internet gateway, NAT gateway, network interface, peering, Transit Gateway and the like) first, then routes that reference a managed prefix list, then propagated routes. Among propagated routes, Direct Connect BGP routes beat static VPN routes, which beat BGP-learned VPN routes. A common surprise follows from the first rule: a static route to a peering for `172.31.0.0/24` silently wins over the same prefix learned from the on-premises VPN.

</details>

Two practical points stand out. In AWS a subnet is "public" *only* because its route table has `0.0.0.0/0` pointing at an internet gateway; there is no checkbox. In Azure, the system route for `0.0.0.0/0` has next hop "Internet" out of the box, and a user-defined route of `0.0.0.0/0` with next hop "virtual appliance" is how you force all traffic leaving a subnet through a firewall VM.

```show
title: A user-defined route sends traffic through a firewall VM
text: In Azure, a VM at 10.20.2.20 sends a packet with an internet server as destination. The subnet gets a user-defined route 0.0.0.0/0, next hop virtual appliance 10.20.1.4.
simplifies: The internet is one host; the firewall VM's own egress is drawn directly.
tables:
  "subnet effective routes":
    columns: [prefix, source, next hop]
    rows:
      - [10.20.0.0/16, system, VNet]
      - [0.0.0.0/0, system, Internet]
stage:
  nodes:
    vm: {at: [100, 220], kind: host, label: VM 10.20.2.20}
    gw: {at: [400, 220], kind: router, label: subnet gateway}
    fw: {at: [650, 60], kind: host, label: firewall VM 10.20.1.4}
    inet: {at: [900, 220], kind: host, label: internet server}
  links: [vm-gw, gw-fw, gw-inet, fw-inet]
simulate:
  - caption: Before the change, the system route 0.0.0.0/0 sends the packet straight out of the internet next hop.
    send: [{path: [vm, gw, inet], label: "dst 198.51.100.7", color: "#e8590c"}]
  - caption: You add a user-defined route for 0.0.0.0/0. Same prefix length, and user-defined beats system, so it wins.
    tables: {"subnet effective routes": {set: [["0.0.0.0/0", user-defined, virtual appliance 10.20.1.4]]}}
  - caption: Now the packet goes through the firewall VM first, which needs IP forwarding enabled on its interface.
    send: [{path: [vm, gw, fw, inet], label: "dst 198.51.100.7", color: "#2b8a3e"}]
```

### Traffic inside the network: can a route take it to a firewall?

**The problem and the design shift.** Before August 2021, an AWS subnet route table could not hold a route more specific than the VPC's `local` route, so traffic between two subnets of one VPC (people call it *east-west* traffic, against *north-south* traffic in and out of the network) could not be sent through a firewall by routing alone. AWS's announcement doesn't say why that restriction existed.

AWS changed that in August 2021 ([AWS, August 2021](https://aws.amazon.com/about-aws/whats-new/2021/08/amazon-vpc-subnets)), and the *VPC User Guide* now documents two ways to put a middlebox (a firewall or other appliance) between subnets:

- **A route more specific than `local`.** In subnet A's route table, add a route whose destination is subnet B's range, with the appliance as the target. The destination must match the *entire* range of a subnet in the VPC (you can't pick out half a subnet), and the target must be a network interface (the appliance's), a Gateway Load Balancer endpoint, a NAT gateway or an AWS Network Firewall endpoint. Do the same in subnet B's table for subnet A, so the replies come back through the same appliance.
- **A new target for the `local` route itself.** Replace the target of `local` with the appliance's network interface, a Gateway Load Balancer endpoint or a NAT gateway. Then *all* traffic from that subnet to the rest of the VPC goes through it, including traffic for subnets you add later.

So the honest rule is: **by default** the `local` route keeps VPC traffic inside the VPC, and nothing you add for other destinations can steal it. You can still deliberately send it elsewhere, but only for whole subnets and only through these target types. The hands-on step `platform-cloud-vpc-middlebox` builds exactly this: east-west inspection inside one VPC, with a route more specific than `local`.

<details class="deeper"><summary>Going deeper: AWS's conditions, and how Azure and Google Cloud do it</summary>

The guide's conditions are worth reading as a checklist. The appliance must sit in its own subnet, apart from the traffic it inspects, and its source/destination check must be off. Traffic between two hosts in the *same* subnet can't be routed through an appliance at all.

The security groups of the two VMs must allow each other by address or subnet range: AWS states that a rule naming the other VM's security group does *not* allow the traffic once it flows through a middlebox. And traffic from AWS-managed services (a transit gateway, a NAT gateway, a Network Load Balancer) must not be routed through a middlebox back into the subnet the service is attached to; AWS calls that unsupported.

The other two clouds draw the line differently:

- **Azure** merges your user-defined routes with the system routes, and a user-defined route wins over a system route with the same prefix. Microsoft's own routing example adds a user-defined route for the whole VNet range (`10.0.0.0/16`) with next hop *virtual appliance*, which marks the system route for that range *Invalid*, and a second one for the subnet's own range with next hop *Virtual network*, so traffic inside that subnet stays direct. Azure's advice matches AWS's: deploy the appliance in a different subnet from the resources that route through it, or the route can loop traffic back into the subnet.
- **Google Cloud** doesn't let you create a static route whose destination matches or fits within an existing subnet route (unless the subnet uses *hybrid subnet routing*, a migration feature), and subnet routes are evaluated before static ones. What it offers instead is a **policy-based route**, evaluated before every other route type, which can match on source, destination and protocol and send the traffic to an internal passthrough Network Load Balancer in front of the appliances.

</details>

```show
title: East-west through a firewall
text: In one AWS VPC, a web VM in subnet A (10.20.1.0/24) sends to an app VM in subnet B (10.20.2.0/24). A firewall VM sits in its own subnet.
simplifies: The VPC router is one box; the firewall's own subnet and the reply's identical path back are shown in one step.
tables:
  "subnet A's route table":
    columns: [destination, target]
    rows:
      - [10.20.0.0/16, local]
stage:
  nodes:
    web: {at: [100, 300], kind: host, label: web 10.20.1.10}
    vr: {at: [450, 300], kind: router, label: VPC router}
    fw: {at: [450, 80], kind: host, label: firewall VM}
    app: {at: [850, 300], kind: host, label: app 10.20.2.20}
  links: [web-vr, vr-fw, vr-app]
simulate:
  - caption: With only the local route, the packet for 10.20.2.20 goes straight from subnet A to subnet B. Nothing inspects it.
    send: [{path: [web, vr, app], label: "dst 10.20.2.20", color: "#e8590c"}]
  - caption: You add a route for all of subnet B, 10.20.2.0/24, with the firewall's network interface as target. A /24 is more specific than the /16 local route, so it wins.
    tables: {"subnet A's route table": {set: [["10.20.2.0/24", firewall's network interface]]}}
  - caption: Now the packet goes to the firewall first. Its source/destination check is off, so it may forward a packet that isn't addressed to it.
    send: [{path: [web, vr, fw], label: "dst 10.20.2.20", color: "#2b8a3e"}, {path: [fw, vr, app], label: "dst 10.20.2.20", color: "#2b8a3e", at: 0.5}]
  - caption: Subnet B's table needs the mirror route, 10.20.1.0/24 to the firewall, or the reply goes back directly and a stateful firewall sees only half the conversation.
    send: [{path: [app, vr, fw], label: reply, color: "#1c7ed6"}, {path: [fw, vr, web], label: reply, color: "#1c7ed6", at: 0.5}]
```

```quiz
question: "In AWS you add a route for 10.20.2.128/25 (half of subnet B, 10.20.2.0/24) to a firewall's network interface. What happens?"
choices:
  - text: "The route works, and only the upper half of subnet B is inspected"
    why: "AWS doesn't allow a route that covers part of a subnet inside the VPC."
  - text: "AWS doesn't accept it: a route more specific than local must match a whole subnet's range"
    correct: true
    why: "The VPC User Guide requires the destination to match the entire CIDR block of a subnet in the VPC."
  - text: "It is accepted but ignored, because local always wins"
    why: "Since 2021 a more specific route for a whole subnet does win over local."
```

```quiz
question: "What makes an AWS subnet \"public\"?"
choices:
  - text: "Its route table has 0.0.0.0/0 pointing at an internet gateway"
    correct: true
    why: "There's no checkbox; the route is the definition."
  - text: "A public subnet flag set at creation"
    why: "No such flag decides it; the route table does."
  - text: "Its VMs have public addresses in ip addr"
    why: "VMs never see their public address; it's NAT at the internet gateway."
```

```quiz
question: "In Azure, a system route and a user-defined route both match with prefix 0.0.0.0/0. Which is used?"
choices:
  - text: "The user-defined route"
    correct: true
    why: "After prefix length, Azure prefers user-defined over BGP over system."
  - text: "The system route"
    why: "System routes lose ties to user-defined and BGP routes."
  - text: "Both, with ECMP"
    why: "The tie-break picks one source; it doesn't load-share."
```

## Security groups, network security groups and network ACLs

**Why two different firewall layers exist.** A single VM rarely lives in isolation: it shares a subnet with peers that may have very different jobs. AWS describes security groups as the primary control, attached to individual network interfaces and stateful. It describes network access control lists (ACLs) as a stateless, coarse secondary control at the subnet boundary: they can deny a specific subset of traffic, act as high-level subnet guard rails, and give defense in depth in case an instance is launched without the correct security group.

Clouds filter traffic at two places, and the difference between them is the difference you learned in `services-acls` between a stateless list and a stateful `nftables` filter.

```mermaid
flowchart LR
  NET["traffic arriving<br/>at the subnet"] --> NACL["AWS network ACL<br/>stateless, per subnet"]
  NACL --> SG["security group<br/>stateful, per interface"]
  SG --> VM["VM eth0"]
```

- **Stateful rules** remember connections, exactly like `ct state established,related accept`. If a rule allows an outbound Transmission Control Protocol (TCP) connection with destination port 443, the replies are allowed automatically.
- **Stateless rules** judge each packet on its own. Allowing outbound port 443 is not enough; you must also allow the replies, which arrive with destination ports in the client's ephemeral range (1024–65535 covers every operating system).

The **ephemeral range** is the block of ports an operating system picks source ports from for outgoing connections: 32768–60999 in the Linux kernel's default `ip_local_port_range`, 49152–65535 on Windows Server 2008 and later and on macOS.

AWS documents that a NAT gateway, Elastic Load Balancing and Lambda all use 1024–65535, which is why its guidance is to open that whole block for the reply rule. A network ACL that allows only 32768–65535 (the range AWS uses in its own example) works for Linux clients and silently drops replies on lower ports to connections made through a NAT gateway or a load balancer.

```show
title: A stateless ACL drops the reply
text: A VM at 10.20.2.10 opens a TCP connection to a server at 203.0.113.10 port 8080. The network ACL allows TCP 8080 outbound, and inbound only from the public subnet; the security group allows outbound. Values from a throwaway run of platform-cloud-vpc-network-acls.
simplifies: The ACL and security group are drawn as two boxes in the path; in the lab both are nftables chains on one virtual router, and a NAT gateway sits on the way out.
stage:
  nodes:
    vm: {at: [100, 220], kind: host, label: VM 10.20.2.10}
    sg: {at: [350, 220], kind: switch, label: security group}
    acl: {at: [600, 220], kind: switch, label: network ACL}
    srv: {at: [900, 220], kind: host, label: server 203.0.113.10}
  links: [vm-sg, sg-acl, acl-srv]
simulate:
  - caption: The request leaves with destination port 8080. The security group records the connection; the ACL's outbound rule allows port 8080.
    send: [{path: [vm, sg, acl, srv], label: SYN dst port 8080, color: "#e8590c", pdu: {proto: TCP, Src port: "47744", Dst port: "8080", Flags: SYN}}]
  - caption: The reply comes back with source port 8080 and destination port 47744. The stateless ACL has no inbound rule for 47744, so it drops it; the VM resends its SYN a second later, and again.
    send: [{from: srv, to: acl, label: SYN-ACK dst port 47744, color: "#c2255c", drop: no inbound rule for 47744, pdu: {proto: TCP, Src port: "8080", Dst port: "47744", Flags: SYN-ACK}}]
  - caption: Add an inbound ACL rule for TCP 1024-65535. The security group, being stateful, never needed one.
    send: [{path: [srv, acl, sg, vm], label: SYN-ACK, color: "#2b8a3e"}]
```

```show
title: The ACL's two lists, counted
text: The network ACL of the card above as nftables counted it in the throwaway run, before and after the reply rule.
simplifies: Rules are in plain words, numbered like AWS rules; nft prints them as in that lab's Task 1. Counters are packets.
scene:
  type: table
  from: "throwaway run of platform-cloud-vpc-network-acls, nft list chain on vrouter, curl on app1"
tables:
  "outbound list":
    columns: [rule, match, action, packets]
    rows:
      - ["100", "TCP to port 8080", accept, "0"]
      - ["*", everything else, drop, "0"]
  "inbound list":
    columns: [rule, match, action, packets]
    rows:
      - ["100", "from 10.20.1.0/24, TCP 8080", accept, "0"]
      - ["110", "(not there yet)", "", ""]
      - ["*", everything else, drop, "0"]
simulate:
  - caption: The VM's SYN and its two resends, a second apart, all match outbound rule 100.
    tables: {"outbound list": {set: [["100", "TCP to port 8080", accept, "3"]]}}
    mark: {"outbound list": {"100": ok}}
  - caption: Every SYN-ACK to port 47744 falls through to inbound rule *. Its counter reads 6, and curl prints "no answer" after 3 seconds.
    tables: {"inbound list": {set: [["*", everything else, drop, "6"]]}}
    mark: {"outbound list": {"100": null}, "inbound list": {"*": bad}}
  - caption: Rule 110 goes in before rule *, TCP to ports 1024-65535 from anywhere. The next try's replies match it, 6 packets, and curl gets its answer. Rule * stays at 6.
    tables: {"inbound list": {set: [["110", "TCP to 1024-65535", accept, "6"]]}}
    mark: {"inbound list": {"*": null, "110": ok}}
```

| | AWS security group | AWS network ACL | Azure network security group (NSG) | Google Cloud VPC firewall rule |
|---|---|---|---|---|
| Attached to | Network interfaces | Subnets | Subnets and/or network interfaces | The VPC network, targeted by tag, service account or all instances |
| State | Stateful | Stateless | Stateful | Stateful |
| Rule actions | Allow only | Allow and deny | Allow and deny | Allow and deny |
| Order | All rules evaluated; any allow wins | Numbered; lowest number first, first match wins | Priority 100–4096; lowest first, first match wins | Priority 0–65535; lowest first |
| Default | New group: no inbound, all outbound | Default ACL allows all; a new custom ACL denies all | Built-in rules allow traffic within the VNet and from the load balancer, deny other inbound, allow outbound | Implied rules: deny all ingress, allow all egress |
| Sources and destinations | Address ranges, other security groups, prefix lists | Address ranges only | Address ranges, service tags, application security groups | Address ranges, tags, service accounts |

The most useful feature in that table is **referencing groups instead of addresses**. In AWS, "allow TCP 5432 inbound with the source being security group `app`" means "any interface in group `app`", wherever its address comes from. Azure's application security groups and Google Cloud's network tags and service accounts do the same job. Rules then describe roles rather than subnets, and survive autoscaling.

The same trick works for a load balancer, if it has a group. An AWS Application Load Balancer has a security group that controls what may reach and leave it, and since August 2023 a **Network Load Balancer** can have one too ([AWS, August 2023](https://aws.amazon.com/about-aws/whats-new/2023/08/network-load-balancer-supports-security-groups)). The backends' rule then becomes "allow the listener port from the load balancer's group", and AWS documents that this works **even while the load balancer preserves the client's address**: clients reach the backends only through the load balancer, never directly.

<details class="deeper"><summary>Going deeper: security groups on a Network Load Balancer</summary>

You can only give a Network Load Balancer security groups when you create it; one created without any can never get them later, while one created with them can change them at any time. With a group on it, say `sg-nlb`, the target rules are "listener port from `sg-nlb`" and "health check port from `sg-nlb`". Without a group, the targets must allow the approved clients' addresses when client addresses are preserved, or the load balancer's private addresses when they aren't.

Health checks are subject to the load balancer group's *outbound* rules but not its inbound ones, so an outbound rule that blocks them marks every target unhealthy. Traffic arriving through AWS PrivateLink is a special case: by default the inbound rules apply to it with the client's private address as source, and you can turn that off.

</details>

<details class="deeper"><summary>Going deeper: how a stateful cloud filter tracks connections</summary>

"Stateful" means the host keeps a connection table beside the rules, as Linux's conntrack does. AWS documents its version in detail, and the same ideas apply to the other two clouds:

- **What is tracked.** Internet Control Message Protocol (ICMP) traffic is always tracked. A TCP or User Datagram Protocol (UDP) flow is *not* tracked when a rule allows it from or to all addresses (`0.0.0.0/0` or `::/0`) and a rule in the other direction allows all response traffic on any port; replies are then allowed by that rule, not by tracking. Everything else is tracked, and so is every connection made through a NAT gateway, a Network Load Balancer and a few other AWS services.
- **Rule changes don't cut tracked connections.** Removing an allow rule stops new connections, but a tracked connection keeps working until it times out. An *untracked* flow is cut the moment the rule that allows it goes. So the same rule change can drop one Secure Shell (SSH) session and leave another open, depending on how narrow the original rule was. Network ACLs, being stateless, cut traffic at once.
- **Idle timeouts**, configurable per network interface. For an established TCP connection AWS documents a default of 432,000 seconds (5 days) on most instance types, and 350 seconds on the newest (Nitro v6) types. A UDP flow seen in one direction or one request and reply times out after 30 seconds by default; a UDP "stream" with more exchanges after 180 seconds ([AWS, connection tracking](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/security-group-connection-tracking.html)).
- **Table size.** Each instance type has a maximum number of tracked connections. When it's reached, packets of new connections are dropped; the Elastic Network Adapter (ENA) network performance metric `conntrack_allowance_exceeded` counts them.

Azure documents the same behavior for network security groups: a flow record makes the rules stateful, and removing a rule affects only new connections. Google Cloud firewall rules are stateful too, and you cannot write a rule that denies the reply traffic of an allowed connection.

</details>

<details class="deeper"><summary>Going deeper: where the two filter layers came from</summary>

**Filters.** Security groups are the older layer: Werner Vogels lists them, with public addresses assigned when an instance started, among the features of the flat EC2-Classic network that EC2 launched with in 2006 ([Vogels, 2023](https://www.allthingsdistributed.com/2023/09/farewell-ec2-classic.html)). The first Amazon VPC beta in August 2009 left them out, because its subnets were there to isolate logically distinct functions ([Barr, August 2009](https://aws.amazon.com/blogs/aws/introducing-amazon-virtual-private-cloud-vpc/)).

Both layers came to the VPC with the networking release Jeff Barr announced on 14 March 2011. He described network ACLs as lists you attach to subnets, with Allow and Deny rules that filter inbound and outbound traffic on any protocol. Security groups arrived in the VPC with new abilities: outbound filtering, rules that match any Internet Protocol (IP) protocol, and adding or removing groups on a running instance ([Barr, 2011](https://aws.amazon.com/blogs/aws/new-approach-amazon-ec2-networking/)).

</details>

An Azure network security group attached to both a subnet and a network interface is evaluated twice: for inbound traffic the subnet's group first and then the interface's, for outbound traffic in the reverse order. Traffic must be allowed by both, which is a frequent source of "I opened the port and it's still blocked".

Every NSG also carries default rules at the bottom of its priority range, which you can override with your own lower numbers but can't delete. They are:

- **Inbound:** `AllowVNetInBound` (65000), `AllowAzureLoadBalancerInBound` (65001) and `DenyAllInBound` (65500).
- **Outbound:** `AllowVnetOutBound` (65000), `AllowInternetOutBound` (65001) and `DenyAllOutBound` (65500).

The trap is the **`VirtualNetwork` service tag** used by the first rule: it means not only the VNet's own range but also peered VNets and on-premises prefixes learned through a VPN or ExpressRoute gateway. Out of the box, then, every peered network and the whole on-premises estate can reach every port on every VM. Segmentation starts with a deny rule whose priority number is lower than 65000, so it is evaluated first.

Google Cloud firewall rules have one tie-break worth remembering: when an allow rule and a deny rule have the same priority, the deny rule wins. The implied rules (deny all ingress, allow all egress) apply only when no rule matches, and packets to and from the metadata server at `169.254.169.254` are never subject to firewall rules at all.

```show
title: An Azure NSG on subnet and interface checks twice
text: Inbound TCP 443 to a VM whose subnet NSG allows 443 but whose interface NSG doesn't.
simplifies: The two NSGs are drawn as boxes in the path.
stage:
  nodes:
    cli: {at: [100, 220], kind: host, label: client}
    snsg: {at: [380, 220], kind: switch, label: subnet NSG}
    nnsg: {at: [640, 220], kind: switch, label: interface NSG}
    vm: {at: [900, 220], kind: host, label: VM}
  links: [cli-snsg, snsg-nnsg, nnsg-vm]
simulate:
  - caption: Inbound, the subnet's NSG is evaluated first, and it allows TCP 443.
    send: [{from: cli, to: snsg, label: dst port 443, color: "#e8590c"}]
  - caption: Then the interface's NSG is evaluated. It has no allow for 443, so the default inbound deny drops the packet. Both must allow it.
    send: [{from: snsg, to: nnsg, label: dst port 443, color: "#e8590c", drop: interface NSG denies}]
```

```quiz
question: "An AWS network ACL allows outbound and inbound TCP 443 only. Why can't a VM load HTTPS sites?"
choices:
  - text: "The ACL is stateless, and the replies arrive with ephemeral destination ports that no inbound rule allows"
    correct: true
    why: "Stateless rules must allow the reply direction explicitly."
  - text: "Security groups block the replies"
    why: "Security groups are stateful and allow replies automatically."
  - text: "HTTPS uses UDP"
    why: "HTTPS here runs over TCP port 443."
```

```quiz
question: "What does an AWS security group rule with source security group app allow?"
choices:
  - text: "Traffic whose source is any interface in group app, whatever its address"
    correct: true
    why: "Groups follow interfaces, so rules survive address changes and scaling."
  - text: "Traffic whose source is the subnet named app"
    why: "It refers to interfaces in the group, not a subnet."
  - text: "Only the first VM created in group app"
    why: "Every interface in the group is matched."
```

```quiz
question: "An AWS security group has an allow rule and you want to block one address. What do you do?"
choices:
  - text: "Use a network ACL deny, because security groups have allow rules only"
    correct: true
    why: "Network ACLs can deny; security groups can't."
  - text: "Add a deny rule with a lower number to the security group"
    why: "Security groups have no deny rules and no ordering."
  - text: "Add a higher-priority allow"
    why: "Any allow wins in a security group; it can't block."
```

## Getting to the internet: internet gateways, public addresses and NAT

**The VM never holds its public address.** On a traditional server, a public IP address is bound directly to the operating system's network interface. In AWS the instance is only aware of its private address, and the internet gateway provides the one-to-one NAT on its behalf.

The consequence is that tools inside the VM only see its private address, which surprises engineers debugging inbound traffic for the first time.

```mermaid
flowchart LR
  subgraph VPC["AWS VPC 10.20.0.0/16"]
    PRIV["private VM<br/>10.20.2.20"] --> NATGW["NAT gateway<br/>in public subnet"]
    PUB["public VM<br/>10.20.1.10<br/>elastic IP 203.0.113.10"]
  end
  NATGW --> IGW["internet gateway"]
  PUB --> IGW
  IGW --> INET["internet"]
```

Follow the source address of two packets leaving that VPC. Both examples use an *elastic IP*, AWS's name for a public address you allocate and keep:

1. **The public VM.** Its operating system only knows its private address, `10.20.1.10`; `ip addr` inside the VM never shows the public one. The packet leaves with source address `10.20.1.10`. The **internet gateway** performs one-to-one NAT, rewriting the source address to the VM's elastic IP `203.0.113.10`. Replies arrive with destination address `203.0.113.10` and are rewritten back.
2. **The private VM.** Its subnet's route table points `0.0.0.0/0` at the NAT gateway. The **NAT gateway** performs many-to-one source NAT, with port translation like `services-nat` taught, rewriting the source address to the NAT gateway's own private address; its route then sends the packet through the internet gateway, which maps that to the NAT gateway's elastic IP. Nobody on the internet can open a connection with a destination of the private VM.

```show
title: Two ways out of a VPC, and which source the internet sees
text: Follow the source address of two packets leaving AWS VPC 10.20.0.0/16 for an internet server.
simplifies: The NAT gateway's own private address is left out; addresses are examples.
stage:
  nodes:
    pub: {at: [100, 100], kind: host, label: public VM 10.20.1.10}
    priv: {at: [100, 340], kind: host, label: private VM 10.20.2.20}
    nat: {at: [380, 340], kind: router, label: NAT gateway}
    igw: {at: [640, 220], kind: router, label: internet gateway}
    inet: {at: [900, 220], kind: host, label: internet server}
  links: [pub-igw, priv-nat, nat-igw, igw-inet]
simulate:
  - caption: The public VM's packet leaves with source address 10.20.1.10. The internet gateway rewrites the source to its elastic IP 203.0.113.10, one to one.
    send: [{from: pub, to: igw, label: "src 10.20.1.10", color: "#e8590c"}, {from: igw, to: inet, label: "src 203.0.113.10", color: "#e8590c", at: 0.5, pdu: {proto: IPv4, Src: 203.0.113.10, Dst: internet server}, new: [Src]}]
  - caption: The private VM's route for 0.0.0.0/0 has the NAT gateway as next hop, which translates the source address and port, many to one.
    send: [{from: priv, to: nat, label: "src 10.20.2.20", color: "#e8590c"}]
  - caption: The internet gateway maps the NAT gateway's address to its elastic IP. The server sees that address, never the private VM's.
    send: [{path: [nat, igw, inet], label: src NAT gateway EIP, color: "#e8590c"}]
  - caption: A connection attempt with the private VM as destination has no mapping, so it can't get in.
    send: [{from: inet, to: igw, label: new connection, color: "#c92a2a", drop: no inbound mapping}]
```

Google Cloud uses external IP addresses on VMs in a one-to-one NAT configuration, and Cloud NAT gives private VMs outbound access. Azure has public IP addresses, NAT Gateway and outbound rules on its load balancer.

Azure also had **default outbound access**: VMs with no explicit outbound method still reached the internet through an address Azure chose. Microsoft is changing that default: according to its *Default outbound access* documentation, new virtual networks created with the API version released after 31 March 2026 default to private subnets (existing virtual networks are not changed; [Microsoft, default outbound access](https://learn.microsoft.com/en-us/azure/virtual-network/ip-services/default-outbound-access)), so new designs need an explicit NAT Gateway, public IP or load balancer outbound rule.

Microsoft gives three reasons: security (default internet access contradicts Zero Trust principles), clarity (explicit connectivity is preferred over implicit access) and stability (the default outbound IP isn't customer-owned and can change).

<details class="deeper"><summary>Going deeper: the limits of a NAT gateway</summary>

A many-to-one NAT has a finite number of source ports per public address, so it has a documented ceiling. AWS states that each IPv4 address on a NAT gateway supports up to 55,000 simultaneous connections to *each unique destination* (destination address, port and protocol), and that a NAT gateway can hold up to 8 addresses ([AWS, NAT gateway basics](https://docs.aws.amazon.com/vpc/latest/userguide/nat-gateway-basics.html)). A fleet of private VMs all talking to one busy API endpoint reaches that long before total traffic is high. When it does, new connections fail; the fix AWS documents is more addresses on the gateway, more gateways, or fewer connections.

The NAT gateway also has an **idle timeout**: AWS documents that a connection idle for 350 seconds or more times out, and that the gateway then answers any further packet on it with a TCP reset rather than a normal close. Applications with long idle pools should send TCP keepalives more often than that. Azure NAT Gateway and Google Cloud NAT have their own port and idle-timeout limits; check each provider's current page rather than carrying the AWS numbers over.

</details>

<details class="deeper"><summary>Going deeper: where the NAT gateway came from</summary>

**NAT gateways.** NAT for private subnets started as something you ran yourself: on 14 March 2011 AWS offered a NAT instance, an ordinary EC2 instance running an image AWS supplied, billed at the usual hourly rate ([Barr, 2011](https://aws.amazon.com/blogs/aws/new-approach-amazon-ec2-networking/)). On 17 December 2015 Jeff Barr announced the managed NAT gateway, so customers no longer had to configure, run, monitor and scale a cluster of NAT instances, at least two of them for high availability; at launch each gateway could handle up to 10 Gbps of bursty Transmission Control Protocol (TCP), User Datagram Protocol (UDP) and Internet Control Message Protocol (ICMP) traffic ([Barr, 2015](https://aws.amazon.com/blogs/aws/new-managed-nat-network-address-translation-gateway-for-aws/)).

</details>

For IPv6, none of the three translates addresses: VMs get global addresses, and AWS offers an *egress-only internet gateway* to allow outbound connections while blocking inbound ones, which is a stateful filter, not NAT.

```quiz
question: "Inside an AWS VM with an elastic IP, what does ip addr show?"
choices:
  - text: "Only the private address; the internet gateway does the one-to-one NAT outside the VM"
    correct: true
    why: "The VM never sees its public address."
  - text: "Both the private and the elastic IP"
    why: "The elastic IP isn't configured on the VM's interface."
  - text: "Only the elastic IP"
    why: "The VM's OS knows only its private address."
```

```quiz
question: "What does an AWS egress-only internet gateway do for IPv6?"
choices:
  - text: "Allows outbound connections and blocks inbound ones with a stateful filter, without translating addresses"
    correct: true
    why: "IPv6 VMs have global addresses, so no NAT is needed."
  - text: "Performs NAT66 like a NAT gateway"
    why: "None of the three clouds translates IPv6 addresses."
  - text: "Blocks all IPv6 traffic"
    why: "Replies to outbound connections are allowed."
```

## Load balancers

A load balancer spreads incoming traffic across several servers, its *backends*. Each cloud sells several kinds, and the table groups them by the job they do.

| Job | AWS | Azure | Google Cloud |
|---|---|---|---|
| Layer 4, passes the client's address through | Network Load Balancer | Azure Load Balancer | Passthrough Network Load Balancer |
| Layer 7 Hypertext Transfer Protocol (HTTP) and HTTP Secure (HTTPS) proxy, regional | Application Load Balancer | Application Gateway | Regional Application Load Balancer |
| Layer 7, global, at the provider's edge | Amazon CloudFront, a content delivery network (CDN), in front of a load balancer | Front Door | Global external Application Load Balancer (one anycast address) |
| Steering traffic through firewall appliances | Gateway Load Balancer (Geneve, User Datagram Protocol (UDP) port 6081) | Gateway Load Balancer | Third-party appliances behind internal passthrough load balancers |

The layer 4 versus layer 7 choice is the one that changes what backends see. A Layer 7 load balancer terminates the client's TCP and Transport Layer Security (TLS) connection and opens a new one to the backend, so the backend sees the load balancer's address as the source and must read the client's address from the `X-Forwarded-For` header.

A passthrough load balancer rewrites only the destination, so the backend sees the real client address, and its security rules must allow the clients, not just the load balancer.

AWS has one way around that last part: a Network Load Balancer created with a security group can be named as the source in the backends' rules, and AWS documents that this works even while the client's address is preserved (see the security groups section above).

Health checks are the other half of a load balancer: probes that decide which backends may receive traffic. They come from somewhere specific, and the backends' rules must allow that source:

- **Azure:** all of an Azure Load Balancer's IPv4 probes come from `168.63.129.16`, which the `AzureLoadBalancer` service tag (and the default NSG rule above) allows; Microsoft documents that if you don't allow that address, the probe fails and the backend is marked down.
- **Google Cloud:** health checks for most load balancer types come from `35.191.0.0/16`, and the requests a Google Front End proxies come from `35.191.0.0/16` **and** `130.211.0.0/22`, so a global Application Load Balancer's backends must allow both.
- **AWS:** a network ACL that denies all traffic from `0.0.0.0/0` or from the subnet's own range stops the load balancer's health checks.

In each case, "all backends unhealthy" right after a firewall change is the first sign.

<details class="deeper"><summary>Going deeper: Google Cloud's probe and proxy ranges, type by type</summary>

Google's *Health checks overview* lists `35.191.0.0/16` as the probe source for the proxy load balancers (Application and proxy Network Load Balancers) and the internal passthrough Network Load Balancer. A regional external passthrough Network Load Balancer adds `209.85.204.0/22` (and `209.85.152.0/22` for target pools), and a global external passthrough Network Load Balancer uses `136.124.104.0/22` and `136.124.108.0/22` instead.

Health checks are not the only traffic to allow. Google's *Firewall rules* page for load balancing says that the *proxied* traffic from the Google Front Ends (the global and classic Application Load Balancers and the global and classic proxy Network Load Balancers) reaches instance-group backends from `35.191.0.0/16` and `130.211.0.0/22`. Allow only the first and the backends pass their health checks while requests from the second range are dropped: a confusing pair of symptoms. Check the page for your load balancer type rather than copying a rule from an old project.

</details>

<details class="deeper"><summary>Going deeper: keeping the client address through a proxy</summary>

When a load balancer must proxy (terminate TCP) but the backend still needs the client's address for something other than HTTP (a mail server, a database proxy, a TLS service that terminates itself), the **PROXY protocol** carries it. The load balancer sends a short header at the very start of the TCP connection to the backend, before any application data. Version 1 is one line of text, for example `PROXY TCP4 198.51.100.7 10.20.2.30 51514 443`; version 2 is a binary header that starts with a fixed 12-byte signature.

The backend must be configured to expect it: the specification says a receiver must not guess whether a header is present, and a server that isn't expecting one treats it as a malformed request (AWS warns that health checks then fail, for example with HTTP 400).

AWS Network Load Balancers preserve the client address by default for instance targets and for UDP, but not for IP-address targets with TCP or TLS; there you enable client address preservation (only possible when the target is in the same or a peered VPC) or turn on PROXY protocol version 2. A layer 7 load balancer uses `X-Forwarded-For` (and `X-Forwarded-Proto`, `X-Forwarded-Port`) instead, and a backend should trust those headers only from the load balancer's addresses, because any client can send its own.

</details>

<details class="deeper"><summary>Going deeper: where cloud load balancers came from</summary>

**Load balancers.** AWS launched Elastic Load Balancing on 18 May 2009, together with Auto Scaling and Amazon CloudWatch, to spread incoming traffic across instances in one or more Availability Zones; Auto Scaling told the load balancer when instances were launched or terminated ([Barr, 2009](https://aws.amazon.com/blogs/aws/new-aws-load-balancing-automatic-scaling-and-cloud-monitoring-services/)).

</details>

```show
title: What the backend sees, layer 7 against passthrough
text: A client at 198.51.100.7 reaches a backend through two kinds of load balancer.
simplifies: One client, one backend; the load balancer address is an example.
stage:
  nodes:
    cli: {at: [100, 220], kind: host, label: client 198.51.100.7}
    l7: {at: [450, 80], kind: router, label: L7 LB 10.20.1.50}
    l4: {at: [450, 360], kind: router, label: passthrough LB}
    be: {at: [850, 220], kind: host, label: backend 10.20.2.30}
  links: [cli-l7, cli-l4, l7-be, l4-be]
simulate:
  - caption: Layer 7. The load balancer ends the client's TCP and TLS connection and opens a new one. The backend sees source 10.20.1.50 and reads the client from X-Forwarded-For.
    send: [{from: cli, to: l7, label: HTTPS, color: "#e8590c"}, {from: l7, to: be, label: "src 10.20.1.50", color: "#e8590c", at: 0.5, pdu: {proto: HTTP request, Src IP: 10.20.1.50, X-Forwarded-For: 198.51.100.7}}]
  - caption: Passthrough. Only the destination is rewritten, so the backend sees source 198.51.100.7, and its rules must allow the clients.
    send: [{from: cli, to: l4, label: TCP 443, color: "#e8590c"}, {from: l4, to: be, label: "src 198.51.100.7", color: "#e8590c", at: 0.5}]
```

```quiz
question: "Behind a passthrough network load balancer, backends drop all client traffic. Their security group allows only the load balancer's subnet. Why?"
choices:
  - text: "A passthrough load balancer keeps the client's source address, so the rules must allow the clients"
    correct: true
    why: "Only the destination is rewritten."
  - text: "The load balancer needs X-Forwarded-For"
    why: "That's a layer 7 header; passthrough doesn't touch HTTP."
  - text: "Passthrough load balancers need jumbo frames"
    why: "MTU isn't the issue here; the source address is."
```

```quiz
question: "A backend behind an Application Load Balancer logs every request with one private source address. How do you find the real client?"
choices:
  - text: "Read the X-Forwarded-For header"
    correct: true
    why: "The layer 7 proxy opens its own connection and records the client there."
  - text: "Look at the TCP source address"
    why: "That's the load balancer's address."
  - text: "Turn off the source/destination check"
    why: "That setting is for routing VMs, not load balancers."
```

## Choosing a load balancer: five questions

Choosing between the products above comes down to five questions, and each answer changes what you configure on the backends.

**1. Layer 4 or layer 7?** A layer 4 load balancer moves TCP or UDP flows and never reads what is inside them. It is the choice for anything that isn't HTTP (a database, a mail server, DNS, a game protocol), for UDP, and when the backend must see the client's own address. A layer 7 load balancer reads the HTTP request, so it can route `/api` to one group of servers and `/images` to another, and add headers; the price is that it is a proxy, ending the client's connection and opening its own.

**2. How does the backend learn who the client is?** A layer 7 proxy writes the client's address into `X-Forwarded-For`.

At layer 4 there are two ways. With **client address preservation** the packet simply arrives with the client's address as its source, so the backend's rules must allow the clients (or the load balancer's security group). With **PROXY protocol version 2** the source is the load balancer, which *tells* the backend the client's address in a small header at the start of the connection; it works where preservation can't, but the backend must be configured to expect it.

<details class="deeper"><summary>Going deeper: when an AWS Network Load Balancer preserves the client address</summary>

It depends on the target group. Preservation is on by default for targets registered by instance ID, on and fixed for UDP and QUIC (originally Quick UDP Internet Connections; [RFC 9000 §1.2](https://www.rfc-editor.org/rfc/rfc9000.html#section-1.2) says "a name, not an acronym"), and off by default for targets registered by IP address with TCP or TLS, where you can turn it on.

AWS lists the conditions: the traffic must flow directly from the load balancer to the target, which must be in the same VPC or a peered VPC in the same Region. It is not supported through a transit gateway, nor with a Gateway Load Balancer endpoint inspecting traffic between the load balancer and the target. In those designs PROXY protocol version 2 is the way to carry the address (the PROXY protocol fold above has the header format).

</details>

**3. Where does TLS end?** Transport Layer Security can end in three places, and the choice decides who holds the certificate and who can read the traffic:

| | Terminate at the load balancer | Pass through | Re-encrypt |
|---|---|---|---|
| What happens | The load balancer holds the certificate, decrypts, and sends plain traffic to the backend | The load balancer forwards the encrypted bytes untouched; the backend holds the certificate | The load balancer decrypts, inspects or routes, then opens a new TLS connection to the backend |
| AWS | Application Load Balancer HTTPS listener; Network Load Balancer TLS listener | Network Load Balancer TCP listener on port 443 | Application Load Balancer with an HTTPS target group; Network Load Balancer TLS listener with a TLS target group (AWS: the load balancer doesn't validate the targets' certificates, so self-signed ones work) |
| Azure | Application Gateway TLS termination | Azure Load Balancer (layer 4) | Application Gateway end-to-end TLS |
| Good for | Offloading the work; layer 7 routing and headers | Backends that must hold their own keys | Traffic that must stay encrypted on the inside network but still needs layer 7 routing |

With pass-through, the load balancer can't see HTTP, so it can't add `X-Forwarded-For`: the client's address has to come from preservation or PROXY protocol instead.

**4. Should each zone's load balancer node use targets in other zones?** An AWS load balancer has a node in each Availability Zone you enable, and each node gets a share of the clients. **Cross-zone load balancing** decides whether a node may also send to targets in the *other* zones. With it off, a zone with few targets gets the same share as a zone with many, and its servers work harder (the card below plays AWS's own example).

The defaults differ, which catches people moving from one type to the other. On an **Application Load Balancer** cross-zone is always on at the load balancer level (you can turn it off per target group). On a **Network Load Balancer** and a **Gateway Load Balancer** it is **off by default**, and you can turn it on at any time after creation. Azure and Google Cloud describe zone behavior per load balancer type rather than with one switch, so check the type you use.

**5. How do clients find a working region?** A load balancer lives in one region. To survive the loss of a region, something in front has to send clients elsewhere, and there are two designs.

**DNS-based failover** answers the client's lookup with the address of a healthy region: Amazon Route 53 *failover routing* answers with the primary while its health check passes and with the secondary when every primary is unhealthy, and Azure **Traffic Manager**, in Microsoft's words, "works at the DNS level" and never sees the traffic. Its weakness is caching: clients keep the old answer for the record's time to live (TTL).

**One global address** avoids that: Google's global external Application Load Balancer gives the service a single **anycast** address announced from Google's edge, with automatic failover to backends in other regions and, Google notes, no DNS-based load balancing.

<details class="deeper"><summary>Going deeper: TTLs, and where Azure Front Door fits</summary>

Microsoft's Traffic Manager page states the TTL trade-off plainly: shorter values mean more queries to its name servers, longer values mean that moving traffic away from a failed endpoint takes longer, and you can set it as low as 0 seconds. Route 53's active-passive failover behaves the same way, because it too only changes the answer to the next lookup.

Azure **Front Door** is an edge proxy: it ends the client's TCP connection at a nearby point of presence ("split TCP") and keeps its own longer-lived connection to the origin. Its Standard and Premium tiers choose that point of presence during DNS resolution, with unicast addresses, so a client's resolver location matters; only the classic tier, which Microsoft retires on 31 March 2027, uses anycast.

</details>

| Question | AWS | Azure | Google Cloud |
|---|---|---|---|
| Layer 4 | Network Load Balancer | Azure Load Balancer | Passthrough Network Load Balancer (direct server return: replies go from the backend straight to the client) |
| Layer 7, regional | Application Load Balancer | Application Gateway | Regional Application Load Balancer |
| Cross-zone default | Application LB on; Network and Gateway LB off | Per load balancer type | Per load balancer type |
| Multi-region entry | Route 53 failover routing with health checks (DNS) | Traffic Manager (DNS); Front Door (edge proxy) | Global external Application Load Balancer (one anycast address) |

```show
title: Cross-zone off, and the small zone overloads
text: An AWS Network Load Balancer in two Availability Zones. Zone A has 2 targets, zone B has 8. Each zone's node receives half of the clients. The shares are AWS's own example.
simplifies: The clients are one box; two targets stand for zone B's eight. Shares are fractions of all traffic.
tables:
  "share of all traffic, per target":
    columns: [target, cross-zone off, cross-zone on]
    rows:
      - [each target in zone A (2), "", ""]
      - [each target in zone B (8), "", ""]
stage:
  nodes:
    cli: {at: [500, 60], kind: host, label: clients}
    na: {at: [250, 220], kind: router, label: LB node zone A}
    nb: {at: [750, 220], kind: router, label: LB node zone B}
    a1: {at: [150, 400], kind: host, label: zone A targets (2)}
    b1: {at: [850, 400], kind: host, label: zone B targets (8)}
  links: [cli-na, cli-nb, na-a1, nb-b1, na-b1, nb-a1]
simulate:
  - caption: AWS's DNS returns the addresses of the load balancer's nodes, and in AWS's example each zone's node receives 50% of the traffic.
    send: [{from: cli, to: na, label: "50%", color: "#1c7ed6"}, {from: cli, to: nb, label: "50%", color: "#1c7ed6"}]
  - caption: Cross-zone off, the Network Load Balancer default. Node A spreads its 50% over only 2 targets, node B its 50% over 8.
    send: [{from: na, to: a1, label: "50% over 2", color: "#c2255c"}, {from: nb, to: b1, label: "50% over 8", color: "#1c7ed6"}]
    tables: {"share of all traffic, per target": {set: [["each target in zone A (2)", "25%", ""], ["each target in zone B (8)", "6.25%", ""]]}}
  - caption: Cross-zone on. Each node may use all 10 targets, so every target gets 10%, whatever its zone.
    send: [{from: na, to: a1, label: share, color: "#2b8a3e"}, {from: na, to: b1, label: share, color: "#2b8a3e"}, {from: nb, to: b1, label: share, color: "#2b8a3e"}, {from: nb, to: a1, label: share, color: "#2b8a3e"}]
    tables: {"share of all traffic, per target": {set: [["each target in zone A (2)", "25%", "10%"], ["each target in zone B (8)", "6.25%", "10%"]]}}
```

```show
title: DNS failover waits for the cache
text: Route 53 failover routing for app.example.com, primary in one region and secondary in another, with a health check on the primary.
simplifies: One client and one resolver; the health checkers are folded into the DNS box.
stage:
  nodes:
    cli: {at: [100, 220], kind: host, label: client}
    res: {at: [350, 220], kind: server, label: resolver (cache)}
    dns: {at: [350, 40], kind: server, label: Route 53}
    pri: {at: [850, 100], kind: server, label: primary region}
    sec: {at: [850, 360], kind: server, label: secondary region}
  links: [cli-res, res-dns, cli-pri, cli-sec, dns-pri]
simulate:
  - caption: The health check on the primary passes, so Route 53 answers with the primary's address, and the resolver caches it for the record's TTL.
    send: [{from: cli, to: res, label: "app.example.com?", color: "#1c7ed6"}, {from: res, to: dns, label: query, color: "#1c7ed6", at: 0.3}, {from: dns, to: res, label: primary, color: "#1c7ed6", at: 0.6}]
  - caption: The client connects to the primary directly. DNS is not in the data path.
    send: [{from: cli, to: pri, label: HTTPS, color: "#e8590c"}]
  - caption: The primary region fails and its health check fails. Clients holding the cached answer keep trying the primary until the TTL runs out.
    send: [{from: dns, to: pri, label: health check, color: "#c92a2a", drop: unhealthy}, {from: cli, to: pri, label: HTTPS, color: "#c92a2a", drop: region down, at: 0.5}]
  - caption: After the TTL the resolver asks again. With every primary unhealthy, Route 53 answers with the secondary, and the client connects there.
    send: [{from: res, to: dns, label: query, color: "#1c7ed6"}, {from: dns, to: res, label: secondary, color: "#1c7ed6", at: 0.4}, {from: cli, to: sec, label: HTTPS, color: "#2b8a3e", at: 0.7}]
```

```quiz
question: "An AWS Network Load Balancer spans two zones: 2 targets in zone A, 8 in zone B. The 2 targets in A are overloaded. What is the first setting to check?"
choices:
  - text: "The health check interval"
    why: "Health checks decide which targets get traffic, not how traffic is shared across zones."
  - text: "Client address preservation"
    why: "That changes the source address the targets see, not how much traffic each gets."
  - text: "Cross-zone load balancing, which is off by default on a Network Load Balancer"
    correct: true
    why: "With it off, each zone's node keeps its half of the traffic in its own zone: 25% per target in A against 6.25% in B."
```

```quiz
question: "Backends behind a Network Load Balancer TCP listener on port 443 need the client's address, and the targets are reached across a transit gateway. What works?"
choices:
  - text: "PROXY protocol version 2, with the backend configured to expect the header"
    correct: true
    why: "Client address preservation isn't supported through a transit gateway; PROXY protocol carries the address in a header instead."
  - text: "Reading X-Forwarded-For"
    why: "A TCP listener passes the encrypted bytes through; the load balancer can't add HTTP headers."
  - text: "Turning on client address preservation"
    why: "AWS lists a transit gateway path as a case where preservation isn't supported."
```

```quiz
question: "A region fails and Route 53 failover answers with the secondary at once, yet some clients keep failing for several minutes. Why?"
choices:
  - text: "Route 53 must wait for the primary's TLS certificate to expire"
    why: "Certificates play no part in which record Route 53 answers with."
  - text: "Resolvers and clients still hold the old answer until its TTL runs out"
    correct: true
    why: "DNS failover only reaches clients that ask again; a longer TTL means a slower move."
  - text: "The secondary needs cross-zone load balancing on"
    why: "Cross-zone shares traffic inside one load balancer; it doesn't affect DNS answers."
```

## Peering, transit and hybrid connections

**The problem and why peering is non-transitive.** Connecting two virtual networks directly over the provider's private backbone avoids a trip over the internet, so every cloud offers peering. In AWS, VPC peering does not support transitive relationships: if A peers with B and B peers with C, A cannot reach C through B, and peered VPCs cannot have matching or overlapping address ranges (AWS calls a range a Classless Inter-Domain Routing (CIDR) block). The AWS documentation doesn't say why.

The cost is scale: with 50 networks a full mesh needs 1,225 peerings.

```show
title: Peering isn't transitive; a hub is
text: VPC A peers with B, and B peers with C. A tries to reach C.
simplifies: Three VPCs and one hub; addresses are left out.
stage:
  nodes:
    a: {at: [150, 100], kind: router, label: VPC A}
    b: {at: [500, 100], kind: router, label: VPC B}
    c: {at: [850, 100], kind: router, label: VPC C}
    hub: {at: [500, 340], kind: router, label: Transit Gateway}
  links: [a-b, b-c, a-hub, b-hub, c-hub]
simulate:
  - caption: A's packet for C reaches B over the peering. B won't forward peered traffic into another peering, so it's dropped.
    send: [{path: [a, b], label: dst VPC C, color: "#e8590c"}, {from: b, to: c, label: dst VPC C, color: "#e8590c", drop: peering is not transitive, at: 0.5}]
  - caption: With all three attached to a Transit Gateway, the hub's route table knows every VPC, and A reaches C through it.
    send: [{path: [a, hub, c], label: dst VPC C, color: "#2b8a3e"}]
```

```mermaid
flowchart TB
  subgraph Mesh["peering: non-transitive"]
    A1["VPC A"] --- B1["VPC B"]
    B1 --- C1["VPC C"]
    A1 -.-x|"no route via B"| C1
  end
  subgraph Hub["transit hub"]
    HUB["Transit Gateway /<br/>Virtual WAN hub /<br/>Connectivity Center"]
    A2["VPC A"] --- HUB
    B2["VPC B"] --- HUB
    C2["VPC C"] --- HUB
    ONP["on-premises<br/>(VPN or private circuit)"] --- HUB
  end
```

The fix is a **hub**: AWS Transit Gateway (a regional router with its own route tables and attachments), Azure Virtual WAN (Microsoft's managed wide area network (WAN) hub) or a hub VNet with a firewall and "gateway transit" enabled on its peerings, and Google Cloud's Network Connectivity Center. Google Cloud also offers **Shared VPC**, where one host project owns the network and other projects place VMs in its subnets, which avoids peering altogether.

<details class="deeper"><summary>Going deeper: where peering and the hub came from</summary>

**Peering.** Jeff Barr announced VPC peering on 26 March 2014, between VPCs in the same AWS Region, owned by one account or by two, with up to 50 peerings per VPC at launch; peering across Regions was then only planned. It was non-transitive from the start: his example peers an Accounting VPC and an Engineering VPC with a Shared Resources VPC, and Accounting and Engineering still can't reach each other without a peering of their own ([Barr, 2014](https://aws.amazon.com/blogs/aws/new-vpc-peering-for-the-amazon-virtual-private-cloud/)).

**The hub.** The hub came later: announcing AWS Transit Gateway on 26 November 2018, Barr wrote that it was not uncommon for customers to have hundreds of VPCs, and that the existing options were strictly point-to-point, so the number of VPC-to-VPC connections grows quickly. At launch a gateway could take up to 5,000 VPC attachments, each handling up to 50 Gbit/s of bursty traffic, plus VPN connections, with Direct Connect planned for early 2019 ([Barr, 2018](https://aws.amazon.com/blogs/aws/new-use-an-aws-transit-gateway-to-simplify-your-network-architecture/)).

</details>

To reach on-premises networks, each cloud offers an Internet Protocol Security (IPsec) site-to-site VPN and a private circuit (AWS Direct Connect, Azure ExpressRoute, Google Cloud Interconnect). Both use BGP to exchange routes with your routers, so what you learned in the BGP module applies directly: autonomous system (AS) numbers, prefix limits, and path attributes that steer traffic between two links.

| Difference that bites | AWS | Azure | Google Cloud |
|---|---|---|---|
| Scope of the network | Region | Region | Global (subnets regional) |
| Default Maximum Transmission Unit (MTU) inside the network | 9,001 (1,500 via the internet gateway) | 1,500 | 1,460, configurable |
| DNS resolver address | VPC base + 2, and `169.254.169.253` | `168.63.129.16` | `169.254.169.254` (metadata server) |
| Instance metadata | `169.254.169.254` | `169.254.169.254` | `169.254.169.254` |

The MTU row matters because tunnels and gateways limit packet size. Google Cloud's VPC networks use a default MTU of 1,460 bytes and accept any value from 1,300 to 8,896; Google's MTU page doesn't say why the default is 1,460 ([Google Cloud, MTU](https://docs.cloud.google.com/vpc/docs/mtu)). AWS supports jumbo frames with a 9,001-byte MTU, but traffic over an internet gateway is limited to 1,500 bytes.

When a Google Cloud VM talks to an on-premises appliance expecting 1,500 bytes, or vice versa, a VPN or firewall that drops Internet Control Message Protocol (ICMP) fragmentation-needed messages breaks Path MTU Discovery (PMTUD) and black-holes large packets while small pings still succeed.

```quiz
question: "VPC A peers with B and B peers with C. Can A reach C?"
choices:
  - text: "No, peering is non-transitive; add a direct peering or a transit hub"
    correct: true
    why: "All three clouds make peering non-transitive."
  - text: "Yes, through B"
    why: "B won't route peered traffic into another peering."
  - text: "Yes, if the address ranges overlap"
    why: "Peered networks must not overlap at all."
```

```quiz
question: "A Google Cloud VM's large packets with an on-premises appliance as destination vanish, but small ones work. What's a likely cause?"
choices:
  - text: "The VM's default MTU is 1,460 and blocked PMTUD hides the mismatch"
    correct: true
    why: "Without ICMP too-big messages, oversized packets are black-holed."
  - text: "Peering is non-transitive"
    why: "That would block small packets too."
  - text: "The metadata server is unreachable"
    why: "Metadata doesn't affect forwarding of large packets."
```

## Troubleshooting tools, against the Linux ones

Inside the VM, every tool from `hostnet-linux-stack` still works on your side of the virtual NIC. Beyond it, you use the cloud's APIs.

| Question | Linux | AWS | Azure | Google Cloud |
|---|---|---|---|---|
| What routes apply? | `ip route get` | `aws ec2 describe-route-tables` | `az network nic show-effective-route-table` | `gcloud compute routes list` |
| What filters apply? | `nft list ruleset` | `aws ec2 describe-security-groups`, `describe-network-acls` | `az network nic list-effective-nsg` | `gcloud compute firewall-rules list` |
| Would this packet be allowed and where would it go? | `ip route get`, `nft` counters | Reachability Analyzer | Network Watcher IP flow verify and next hop | Connectivity Tests |
| Which flows happened? | `conntrack -L` | VPC Flow Logs | VNet flow logs | VPC Flow Logs |
| Capture packets | `tcpdump` | Traffic Mirroring | Network Watcher packet capture | Packet Mirroring |

The "effective" commands and analyzers matter because they combine every rule source (subnet and interface groups, system and custom routes) into the answer the platform actually applies, which is what you'd otherwise reconstruct by hand.

```show
title: An effective view merges every rule source
text: Azure's effective security rules for a VM's interface combine the subnet NSG and the interface NSG.
simplifies: Two rule sources and one verdict; rule names are examples.
stage:
  nodes:
    snsg: {at: [150, 100], kind: switch, label: subnet NSG}
    nnsg: {at: [150, 340], kind: switch, label: interface NSG}
    eff: {at: [550, 220], kind: router, label: effective rules}
    you: {at: [900, 220], kind: host, label: your query}
  links: [snsg-eff, nnsg-eff, eff-you]
simulate:
  - caption: Both rule sets feed the platform's own combined view.
    send: [{from: snsg, to: eff, label: allow 443, color: "#1c7ed6"}, {from: nnsg, to: eff, label: no allow 443, color: "#1c7ed6"}]
  - caption: az network nic list-effective-nsg returns what the platform really applies, so you don't merge rules by hand.
    send: [{from: eff, to: you, label: "443 inbound: denied", color: "#c92a2a"}]
```

```quiz
question: "Which tool answers \"would this packet be allowed, and where would it go?\" in AWS without sending traffic?"
choices:
  - text: "Reachability Analyzer"
    correct: true
    why: "It analyzes routes and filters along the path, like Azure IP flow verify."
  - text: "VPC Flow Logs"
    why: "Flow logs record flows that happened; they don't predict."
  - text: "Traffic Mirroring"
    why: "That copies real packets for capture."
```

```quiz
question: "Why use az network nic show-effective-route-table rather than reading each route table?"
choices:
  - text: "It combines system, user-defined and BGP routes into the routes the platform actually applies"
    correct: true
    why: "Reconstructing that by hand is where mistakes happen."
  - text: "It's the only way to see user-defined routes"
    why: "You can read route tables directly; the effective view combines them."
  - text: "It runs tcpdump on the host"
    why: "It shows routes, not packets."
```

## Quotas and per-flow limits you'll hit

Every provider publishes limits, and they come in three kinds that fail in different ways:

- **Quotas on objects** (routes per table, rules per group, groups per interface). You hit these at the API: the call that would pass the quota is refused with an error, and nothing changes on the network. Many can be raised by asking; some can't.
- **Limits on the data plane** (packets per second to the DNS resolver, connections per destination through a NAT gateway, bandwidth per VPN tunnel). Nothing refuses anything. Packets are dropped or throttled, and you see it as timeouts, slow transfers or failed lookups, often only at the busiest hour.
- **Per-flow limits.** One TCP connection can only go so fast, however big the pipe. A backup that uses one connection doesn't speed up when you buy more bandwidth; splitting it into several flows does.

The numbers below were read on each provider's quota page in December 2026. They change: treat them as a map of *where* the walls are, and check the current page before you design to one.

| Limit | AWS | Azure | Google Cloud |
|---|---|---|---|
| VPN tunnel throughput | Standard tunnel up to 1.25 Gbps and 140,000 packets per second; large-bandwidth tunnel up to 5 Gbps; neither can be raised | Depends on the gateway size: VpnGw1AZ 650 Mbps aggregate and 30 site-to-site tunnels, up to VpnGw5AZ 10 Gbps and 100 tunnels (benchmarks, not guarantees) | 250,000 packets per second per tunnel, in and out together, which Google puts at roughly 1 to 3 Gbps depending on packet size |
| NAT ports and connections | 55,000 simultaneous connections per NAT gateway address to each unique destination (address, port, protocol); up to 8 addresses | 64,512 source ports per NAT Gateway public address; up to 16 addresses | 64,512 ports per Cloud NAT address; each VM gets a minimum port count (default 64 with static allocation, 32 with dynamic), and that count is its limit of simultaneous connections to one destination |
| NAT gateway capacity | 5 Gbps, scaling to 100 Gbps; 1 million packets per second, scaling to 10 million, beyond which it drops packets | | |
| DNS resolver | 1,024 packets per second per network interface to the Route 53 Resolver (the `.2` address and `169.254.169.253`); can't be raised | | |
| Filter rules | 60 inbound and 60 outbound rules per security group; 5 security groups per interface (up to 16); rules times groups may not exceed 1,000 | 2,000 rules per network security group; 5,000 NSGs per region per subscription | |
| Routes | 500 static routes per route table (up to 1,000); 100 propagated (BGP) routes per route table, which can't be raised (AWS: advertise a default route instead) | | Static routes are counted per VPC network and per peering group; the values are in the project's quota page |
| Tracked connections | Per instance type (see the conntrack note above) | 500,000 concurrent TCP or UDP flows per NIC; Microsoft recommends 100,000 or fewer total connections on 2 to 7 vCPU VMs | Idle TCP connections dropped after 10 minutes, not adjustable |
| One flow | 5 Gbps for a single flow between instances that aren't in the same cluster placement group (up to 10 Gbps inside one) | | 3 Gbps sustained for a single flow to an external address |
| Transit hub | Up to 100 Gbps each direction per VPC attachment per Availability Zone; up to 7,500,000 packets per second | | |

An empty cell means the pages cited give no number of that shape; it doesn't mean "unlimited".

Three of them make good stories: the VPN tunnel ceiling, NAT ports to one busy destination, and the DNS packet rate. All three are data-plane limits, so they show up as slowness or failures, never as an API error.

<details class="deeper"><summary>Going deeper: the three, as they happen</summary>

- **The VPN tunnel ceiling.** A company moves a nightly 2 Gbps replication job onto its AWS Site-to-Site VPN and it never runs faster than about 1.25 Gbps. The tunnel isn't broken; that is its documented maximum, and AWS's way past it is several tunnels used together with equal-cost multipath (ECMP) on a transit gateway, which needs dynamic (BGP) routing, or the large-bandwidth tunnels. `platform-cloud-connect-hybrid-vpn` builds one tunnel; the hybrid-connectivity module builds two.
- **NAT to one busy destination.** Every private VM in a VPC calls the same payment API through one NAT gateway address. Total traffic is low, but the connections all share one destination address, port and protocol, so they all come out of the same 55,000. When they're used up, new connections fail while the gateway's bandwidth graph looks idle. More addresses on the gateway, more gateways, or connection reuse (keepalive pools) fix it. Google's Cloud NAT reaches the same wall much sooner by default: 64 ports per VM means 64 simultaneous connections from that VM to one destination.
- **The DNS packet rate.** A busy application that resolves a name for every request, with no cache in the VM, can pass 1,024 packets per second on one interface. AWS states that the Resolver then rejects the traffic, which looks like random lookup failures. Raising the limit isn't possible; caching answers in the VM cuts the packet rate, and AWS's troubleshooting article on VPC DNS throttling shows how to tell that this is the cause.

</details>

```show
title: NAT ports run out for one destination
text: Many private VMs behind one AWS NAT gateway address all call the same API at 203.0.113.50 port 443. AWS documents 55,000 simultaneous connections per address to each unique destination.
simplifies: The VMs are two boxes; the connection counts are the documented limits, not a measurement.
tables:
  "NAT gateway address 198.51.100.9":
    columns: [destination, connections in use, of]
    rows:
      - [203.0.113.50:443 TCP, "54,990", "55,000"]
      - [192.0.2.80:443 TCP, "200", "55,000"]
stage:
  nodes:
    vms: {at: [100, 220], kind: host, label: private VMs}
    nat: {at: [450, 220], kind: router, label: NAT gateway}
    api: {at: [850, 100], kind: server, label: API 203.0.113.50}
    oth: {at: [850, 360], kind: server, label: other 192.0.2.80}
  links: [vms-nat, nat-api, nat-oth]
simulate:
  - caption: The VMs open connections to the API. Each one takes a source port on the NAT gateway's address for that one destination.
    send: [{path: [vms, nat, api], label: "dst 203.0.113.50:443", color: "#e8590c"}]
    tables: {"NAT gateway address 198.51.100.9": {set: [["203.0.113.50:443 TCP", "55,000", "55,000"]]}}
  - caption: The next new connection to the same destination finds no free port for it, so it fails. Bandwidth is nowhere near its limit.
    send: [{from: vms, to: nat, label: new connection, color: "#c92a2a", drop: no port for this destination}]
  - caption: A connection to a different destination still works, because the 55,000 are counted per destination.
    send: [{path: [vms, nat, oth], label: "dst 192.0.2.80:443", color: "#2b8a3e"}]
  - caption: The fixes AWS documents are more addresses on the gateway (up to 8), more gateways, or fewer connections; reusing connections in the application is the cheapest.
```

```quiz
question: "A 2 Gbps transfer over one AWS Site-to-Site VPN tunnel never goes above about 1.25 Gbps. What's the documented way past that?"
choices:
  - text: "Raise the tunnel's bandwidth quota with a support request"
    why: "AWS lists the per-tunnel maximum as not adjustable."
  - text: "Several tunnels used together with ECMP on a transit gateway, with dynamic routing"
    correct: true
    why: "AWS documents ECMP across tunnels on a transit gateway to aggregate VPN bandwidth; it needs BGP routing."
  - text: "Turn off the source/destination check on the VPN"
    why: "That setting is for VMs that forward traffic; it has nothing to do with tunnel speed."
```

```quiz
question: "Lookups fail at random on a busy AWS instance with no DNS cache, at about the same time every day. Which limit is the likely cause?"
choices:
  - text: "1,024 packets per second per network interface to the Route 53 Resolver"
    correct: true
    why: "AWS states the Resolver rejects traffic beyond it and that the limit can't be raised; cache answers in the VM instead."
  - text: "60 rules per security group"
    why: "Rule quotas are enforced when you add rules, at the API, not on traffic."
  - text: "55,000 connections per NAT gateway destination"
    why: "Queries to the VPC resolver don't pass through a NAT gateway."
```

## What goes wrong and how you'd see it

| Symptom | Likely cause | What to check |
|---|---|---|
| Outbound connections work, replies never arrive (AWS) | Network ACL allows the request port but not the ephemeral reply ports | Network ACL inbound rules; flow log `REJECT` entries |
| A firewall VM forwards nothing | Source/destination check or IP forwarding still enabled on its interface | Interface settings, then the route table pointing at it |
| Cluster failover moves the address but clients still go to the old node | Gratuitous ARP has no effect in a cloud | Use the API to move the address, or a load balancer |
| VPC A reaches B, B reaches C, A can't reach C | Peering is not transitive | Add a transit hub or a direct peering |
| New Azure VMs can't reach the internet | Private subnet by default; no explicit outbound method | NAT Gateway, public IP or load balancer outbound rule |
| All backends unhealthy right after a firewall change | The rules no longer allow the health checks' source (`168.63.129.16` on Azure, Google's probe ranges, the load balancer's group or addresses on AWS) | The provider's health-check source for your load balancer type, against the backend rules |
| Google Cloud backends healthy, yet some requests through a global Application Load Balancer fail | Firewall allows `35.191.0.0/16` but not the proxy range `130.211.0.0/22` | Google's load-balancing firewall rules page for your type |
| New outbound connections to one API fail; other destinations and total bandwidth are fine | NAT ports to that one destination used up (55,000 per address on AWS) | The NAT gateway's CloudWatch metric `ErrorPortAllocation` (above zero: it couldn't allocate a source port); add addresses or reuse connections |
| Servers in the smaller zone are overloaded behind an AWS Network Load Balancer | Cross-zone load balancing is off, the Network Load Balancer default | The load balancer's cross-zone attribute |
| Traffic between two subnets skips the new firewall (AWS) | No route more specific than `local` for the other subnet in one of the two subnets' tables | Both subnets' route tables, for the other subnet's whole range |

The first row is the one people meet first, and its symptom is worth knowing by sight, because nothing in it says "firewall". The connection simply never opens:

```show
title: "The symptom: a connection that never opens"
text: "What a VM in a private subnet sees when its subnet's network ACL allows the request out and has no inbound rule for the reply ports. Same values as the network ACL card above."
simplifies: The ACL is drawn as one box in the path; the security group and NAT gateway are left out, because neither drops anything here.
tables:
  "what the VM sees":
    columns: [time, event]
    rows: []
stage:
  nodes:
    vm: {at: [100, 220], kind: host, label: VM 10.20.2.10}
    acl: {at: [500, 220], kind: switch, label: network ACL}
    srv: {at: [900, 220], kind: host, label: server 203.0.113.10}
  links: [vm-acl, acl-srv]
simulate:
  - caption: The VM sends its SYN for port 8080. The outbound rule allows it, and the server answers.
    send: [{path: [vm, acl, srv], label: SYN, color: "#e8590c"}, {from: srv, to: acl, label: SYN-ACK to 47744, color: "#c2255c", drop: no inbound rule, at: 0.6}]
    tables: {"what the VM sees": {set: [["0 s", "SYN sent, no answer"]]}}
  - caption: Nothing comes back, so the VM's TCP sends the SYN again after about a second. The server answers again; the ACL drops the answer again.
    send: [{path: [vm, acl, srv], label: SYN (again), color: "#e8590c"}, {from: srv, to: acl, label: SYN-ACK, color: "#c2255c", drop: no inbound rule, at: 0.6}]
    tables: {"what the VM sees": {set: [["1 s", "SYN resent, no answer"]]}}
  - caption: "The application gives up with a timeout, not a refusal: curl printed \"no answer\" after 3 seconds in the throwaway run. A refused connection would have come back at once with a reset; silence points at a filter."
    tables: {"what the VM sees": {set: [["3 s", "timeout: no answer"]]}}
  - caption: "The evidence is outside the VM: the subnet's flow log shows the server's replies as REJECT, and the ACL's inbound counter climbs while the outbound rule counts the SYNs."
```

```quiz
question: "A cluster fails over and the shared address moves, but clients still reach the old node. Why?"
choices:
  - text: "The cluster announced the move with a gratuitous ARP, which the cloud ignores"
    correct: true
    why: "Move the address through the API, or use a load balancer."
  - text: "The NAT gateway caches the old node"
    why: "Internal traffic doesn't pass a NAT gateway."
  - text: "Peering isn't transitive"
    why: "Failover inside one network doesn't involve peering."
```

```quiz
question: "New Azure VMs in a fresh subnet can't reach the internet. What's missing?"
choices:
  - text: "An explicit outbound method, such as a NAT Gateway, a public IP or a load balancer outbound rule"
    correct: true
    why: "New subnets are private by default."
  - text: "An inbound NSG rule for port 443"
    why: "Outbound connections need outbound access, and NSGs allow outbound by default."
  - text: "A gratuitous ARP for the gateway"
    why: "ARP doesn't decide internet access in a cloud."
```

## Seen in a running lab

`platform-cloud-vpc-route-tables` builds an AWS-style VPC out of Linux: a router, `vrouter`, plays the
cloud's software-defined network, each subnet route table is a Linux routing table, and associating
a table with a subnet is an `ip rule` matching the ingress interface (the VM's port). After the lab's
first task, the public subnet's ports (`eth1` to `eth3`) use `rt-public`, and the private subnet's
ports (`eth4`, `eth5`) still use `rt-main`, which is empty. These five commands ran on three nodes of one running lab, right after that task; the node's name is written before each command:

```text
vrouter# ip rule
0:	from all lookup local
10:	from all to 10.20.0.0/16 lookup main
101:	from all iif eth1 lookup rt-public
102:	from all iif eth2 lookup rt-public
103:	from all iif eth3 lookup rt-public
104:	from all iif eth4 lookup rt-main
105:	from all iif eth5 lookup rt-main
901:	from all iif eth1 blackhole
902:	from all iif eth2 blackhole
903:	from all iif eth3 blackhole
904:	from all iif eth4 blackhole
905:	from all iif eth5 blackhole
32766:	from all lookup main
32767:	from all lookup default
vrouter# ip route show table rt-public
default via 10.20.255.1 dev eth6
vrouter# ip route get 203.0.113.10 iif eth1 from 10.20.1.10
203.0.113.10 from 10.20.1.10 via 10.20.255.1 dev eth6 table rt-public
    cache iif eth1
web1# ping -c1 -W2 203.0.113.10
PING 203.0.113.10 (203.0.113.10) 56(84) bytes of data.
64 bytes from 203.0.113.10: icmp_seq=1 ttl=62 time=0.122 ms

--- 203.0.113.10 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.122/0.122/0.122/0.000 ms
app1# ping -c1 -W2 203.0.113.10
PING 203.0.113.10 (203.0.113.10) 56(84) bytes of data.

--- 203.0.113.10 ping statistics ---
1 packets transmitted, 0 received, 100% packet loss, time 0ms
```

Read the rules top down, as the kernel does. Rule 10 is the cloud's `local` route: anything for the
VPC's own `10.20.0.0/16` is looked up in `main` first, so no subnet table here can send VPC traffic
elsewhere. That is AWS's default; a route for a whole subnet, more specific than `local`, changes it
(see "Traffic inside the network" above), and `platform-cloud-vpc-middlebox` adds that to this model.

Rules 101 to 105 are the associations, one per VM port. Rules 901 to 905 catch whatever a VM's table
had no route for and drop it, instead of letting it fall through to `main`. `rt-public` holds a
single route, `0.0.0.0/0` to the internet gateway (`10.20.255.1`): that one route is what makes the
subnet public. `ip route get` confirms that web1's packet for the internet server is decided by
`rt-public`. web1 gets its answer; app1, in the private subnet with an empty table, gets nothing.

```show
title: Reading the route table association back
text: The same five commands, one at a time, with the part of each output that matters picked out.
simplifies: Outputs are the captured ones above, trimmed to the lines each step reads (the blackhole rules and ping statistics are trimmed).
scene: {type: terminal, host: "platform-cloud-vpc-route-tables", prompt: "#", from: "platform-cloud-vpc-route-tables, run after Task 1 (capture above)"}
simulate:
  - caption: On vrouter, ip rule lists the policy rules in the order the kernel tries them. Rule 10 is the local route; 101 and 104 are two subnet associations.
    run:
      cmd: "vrouter# ip rule"
      out: |
        0:	from all lookup local
        10:	from all to 10.20.0.0/16 lookup main
        101:	from all iif eth1 lookup rt-public
        104:	from all iif eth4 lookup rt-main
        901:	from all iif eth1 blackhole
      hl: {"10:	from all to 10.20.0.0/16 lookup main": info, "101:	from all iif eth1 lookup rt-public": ok, "104:	from all iif eth4 lookup rt-main": warn}
  - caption: rt-public holds one route, to the internet gateway. That one route is what makes the subnet public.
    run:
      cmd: "vrouter# ip route show table rt-public"
      out: |
        default via 10.20.255.1 dev eth6
      hl: {"default via 10.20.255.1": ok}
  - caption: ip route get asks the kernel what it would do with web1's packet. The answer names the table that decided it.
    run:
      cmd: "vrouter# ip route get 203.0.113.10 iif eth1 from 10.20.1.10"
      out: |
        203.0.113.10 from 10.20.1.10 via 10.20.255.1 dev eth6 table rt-public
            cache iif eth1
      hl: {"table rt-public": ok}
  - caption: web1, in the public subnet, gets its answer.
    run:
      cmd: "web1# ping -c1 -W2 203.0.113.10"
      out: |
        64 bytes from 203.0.113.10: icmp_seq=1 ttl=62 time=0.122 ms
        1 packets transmitted, 1 received, 0% packet loss, time 0ms
      hl: {"1 received": ok}
  - caption: app1's subnet still uses the empty rt-main, so its packet matches no route and the blackhole rule drops it.
    run:
      cmd: "app1# ping -c1 -W2 203.0.113.10"
      out: |
        1 packets transmitted, 0 received, 100% packet loss, time 0ms
      hl: {"0 received, 100% packet loss": bad}
```

## Summary

- A cloud virtual network has no layer 2. The host's software answers ARP itself, looks the destination up in a mapping service and encapsulates the packet, so broadcast and address takeover by gratuitous ARP don't work, and AWS alone offers multicast, through a Transit Gateway feature.
- Every packet passes the host's virtual switch and its rules, even between two VMs in one subnet.
- All three clouds pick a route by longest prefix first. They differ in where routes attach and in how they break ties.
- In AWS a subnet is public only because its route table sends its default route to an internet gateway, and a VM never sees its own public address.
- Security groups are stateful and allow only; AWS network ACLs are stateless and numbered, so they need a rule of their own for replies to ephemeral ports.
- A layer 7 load balancer opens its own connection, so the backend sees the load balancer; a passthrough one keeps the client's address, so the backend's rules must allow the clients.
- Peering is not transitive in any of the three clouds. A transit hub joins many networks and on-premises links with one attachment each.
- Quotas on objects fail at the API with an error, while data-plane and per-flow limits show up as timeouts, slowness or failed lookups.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Mapping service | the provider's record of which host holds each address | A network with no layer 2 |
| Source/destination check | the anti-spoofing check that drops packets whose source address isn't assigned to the interface | A network with no layer 2 |
| Local route | the built-in route for the VPC's own range, which lets all its subnets reach each other | Route tables |
| East-west traffic | traffic between subnets of one network; north-south traffic goes in and out of it | Traffic inside the network: can a route take it to a firewall? |
| Security group | AWS's stateful, allow-only filter on a network interface | Security groups, network security groups and network ACLs |
| Network ACL | AWS's stateless, numbered filter on a subnet, with allow and deny rules | Security groups, network security groups and network ACLs |
| Ephemeral range | the ports an operating system picks source ports from for outgoing connections | Security groups, network security groups and network ACLs |
| Internet gateway | the AWS gateway that translates one private address to one public address | Getting to the internet: internet gateways, public addresses and NAT |
| NAT gateway | many-to-one source NAT with port translation, for outbound connections of private VMs | Getting to the internet: internet gateways, public addresses and NAT |
| Client address preservation | a layer 4 load balancer delivers packets with the client's address still as the source | Choosing a load balancer: five questions |
| Cross-zone load balancing | whether a load balancer's node in one zone may send to targets in other zones | Choosing a load balancer: five questions |
| Transit hub | a central router every network attaches to, such as AWS Transit Gateway | Peering, transit and hybrid connections |

## Check your understanding

1. An on-premises active/standby firewall pair uses VRRP to move `10.20.1.5` between its members. Why does that fail in a cloud, and what are two replacements?

   <details class="deeper"><summary>Answer</summary>

   VRRP announces the move with gratuitous ARP, but the cloud's mapping service, not ARP, decides which interface owns an address, and multicast VRRP advertisements aren't delivered either. Replacements: move the secondary address (or update the route table next hop) through the cloud API on failover, or put both members behind a load balancer with health checks.

   </details>

2. An AWS subnet's network ACL allows outbound TCP 443 and inbound TCP 443, nothing else. A VM in it can't load any HTTPS website. Why?

   <details class="deeper"><summary>Answer</summary>

   Network ACLs are stateless. The replies come back with source port 443 and a destination port in the VM's ephemeral range (for Linux 32768–60999), which no inbound rule allows. Add an inbound rule for TCP 1024–65535, or rely on security groups, which are stateful.

   </details>

3. A private VM at `10.20.2.20` opens a connection with a server on the internet through a NAT gateway. What source address does the server see, and does `ip addr` on the VM show it?

   <details class="deeper"><summary>Answer</summary>

   The NAT gateway's elastic IP address. No: the VM only knows its private address, and translations happen in the NAT gateway and internet gateway, outside the VM.

   </details>

4. In Google Cloud, two custom static routes for `0.0.0.0/0` exist: priority 900 via a firewall VM and priority 1000 via the default internet gateway. Which one is used, and when would the other be used?

   <details class="deeper"><summary>Answer</summary>

   Both have the same prefix length, so the lower priority number wins: priority 900 via the firewall VM. The priority 1000 route is used if the first is removed or doesn't apply to the VM (for example, if it is limited by network tag to other VMs).

   </details>

5. Why do backends behind an Application Load Balancer see the load balancer's addresses as the source address, while backends behind a passthrough Network Load Balancer see the client's?

   <details class="deeper"><summary>Answer</summary>

   The Application Load Balancer is a proxy: it terminates the client's TCP connection and opens a new one, whose source address is its own (the client address goes in `X-Forwarded-For`). A passthrough load balancer only rewrites the destination address of the client's own packets.

   </details>

## Where you'll see this

- `platform-cloud-primer`: the map of the Cloud networking area, and how its labs model a cloud, by hand here and through the AWS API with OpenTofu later.
- `platform-cloud-vpc`, `platform-cloud-connect` and `platform-cloud-troubleshooting`: every construct in this reading built by hand in Linux and FRR, then four tickets that make you read them back.
- `platform-cloud-vpc-middlebox`: east-west inspection inside one VPC, with a route more specific than the `local` route.
- `services-nat` and `services-acls`: source NAT with port translation, and stateless lists against stateful filters, the mechanisms behind NAT gateways, network ACLs and security groups.
- `hostnet-linux-namespaces`: the Linux bridge whose broadcast and MAC learning a cloud network replaces.
- `platform-docker`: published ports and source NAT on one host, the same pattern as a NAT gateway. Containers and Kubernetes are now their own area; `platform-reading-kubernetes` is its map.
- `k8sops-reading-openshift` and `platform-kubernetes`: clusters that usually run on these clouds and add their own overlay on top.
- `dc-reading-vxlan-evpn-l2`: how a data center fabric does the address-to-host mapping with a control plane, much as a cloud's mapping service does.

## Reference

- [RFC 7348, *Virtual eXtensible Local Area Network (VXLAN)*](https://www.rfc-editor.org/rfc/rfc7348.html), Section 3 (4,094 VLAN limit and multi-tenant isolation problem statement)
- Dalton et al., [*Andromeda: Performance, Isolation, and Velocity at Scale in Cloud Network Virtualization*](https://www.usenix.org/conference/nsdi18/presentation/dalton), 15th Symposium on Networked Systems Design and Implementation, April 2018; Firestone et al., [*Azure Accelerated Networking: SmartNICs in the Public Cloud*](https://www.usenix.org/conference/nsdi18/presentation/firestone), 15th Symposium on Networked Systems Design and Implementation, 2018; AWS, [*The Security Design of the AWS Nitro System*](https://docs.aws.amazon.com/whitepapers/latest/security-design-of-aws-nitro-system/the-components-of-the-nitro-system.html)
- [Amazon VPC User Guide, *Compare security groups and network ACLs*](https://docs.aws.amazon.com/vpc/latest/userguide/infrastructure-security.html#VPC_Security_Comparison) and [*Unsupported VPC peering configurations*](https://docs.aws.amazon.com/vpc/latest/peering/invalid-peering-configurations.html) (non-transitive peering)
- [Google Cloud, *Maximum transmission unit*](https://docs.cloud.google.com/vpc/docs/mtu) (default VPC MTU of 1,460 bytes, configurable from 1,300 to 8,896)
- AWS documentation, *Amazon VPC User Guide*: subnets and reserved addresses, route tables and route priority, internet gateways, NAT gateways, security groups, network ACLs, VPC peering, Transit Gateway, VPC Flow Logs, Reachability Analyzer, Traffic Mirroring; *Amazon EC2 User Guide*: network MTU (9001 within a VPC), source/destination check; *Elastic Load Balancing* guides
- Microsoft Learn, *Azure Virtual Network documentation*: VNet FAQ (no broadcast or multicast), reserved addresses, *Virtual network traffic routing* (system and user-defined routes, selection order), *Network security groups: how it works* (evaluation order and default rules), *Default outbound access*, VNet peering and gateway transit, Virtual WAN; *Azure Load Balancer*, *Application Gateway*, *Front Door*, *Network Watcher*
- Google Cloud documentation, *VPC network overview*: global networks and regional subnets, reserved addresses, MTU (1460 default), routes and priorities, *VPC firewall rules* (implied rules), *Cloud NAT overview*, VPC Network Peering, Shared VPC, Network Connectivity Center, *Cloud Load Balancing overview*, Connectivity Tests, Packet Mirroring
- [AWS, *Amazon EC2 security group connection tracking*](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/security-group-connection-tracking.html): tracked, untracked and automatically tracked flows, idle timeouts, `conntrack_allowance_exceeded`
- [AWS, *NAT gateway basics*](https://docs.aws.amazon.com/vpc/latest/userguide/nat-gateway-basics.html) and [*Troubleshoot NAT gateways*](https://docs.aws.amazon.com/vpc/latest/userguide/nat-gateway-troubleshooting.html): 55,000 connections per unique destination per address, up to 8 addresses, ports 1024–65535, 350-second idle timeout and the RST
- [AWS, *How route priority works*](https://docs.aws.amazon.com/vpc/latest/userguide/route-tables-priority.html) and [*Custom network ACLs*](https://docs.aws.amazon.com/vpc/latest/userguide/custom-network-acl.html) (ephemeral ports by client type: Elastic Load Balancing, NAT gateway and Lambda 1024–65535, Windows Server 2008 and later 49152–65535, example range 32768–65535; health checks blocked by a deny-all ACL)
- Linux default `net.ipv4.ip_local_port_range` 32768–60999 ([kernel *ip-sysctl* documentation](https://docs.kernel.org/networking/ip-sysctl.html)); macOS `net.inet.ip.portrange.first`/`.last` 49152–65535 (read with `sysctl` on macOS)
- [Microsoft Learn, *Azure network security groups overview*](https://learn.microsoft.com/en-us/azure/virtual-network/network-security-groups-overview) (default rules and priorities, flow records), [*Azure service tags overview*](https://learn.microsoft.com/en-us/azure/virtual-network/service-tags-overview) (`VirtualNetwork`, `AzureLoadBalancer`), [*Virtual network traffic routing*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-networks-udr-overview) (None next hop, selection order), [*Azure Load Balancer health probes*](https://learn.microsoft.com/en-us/azure/load-balancer/load-balancer-custom-probe-overview) (probe source `168.63.129.16`)
- [Google Cloud, *VPC firewall rules*](https://docs.cloud.google.com/firewall/docs/firewalls) (deny wins ties, metadata server exempt, stateful), [*Health checks overview*](https://docs.cloud.google.com/load-balancing/docs/health-check-concepts) (probe ranges per load balancer type: `35.191.0.0/16`; `209.85.204.0/22` and `209.85.152.0/22`; `136.124.104.0/22` and `136.124.108.0/22`) and [load balancing *Firewall rules*](https://docs.cloud.google.com/load-balancing/docs/firewall-rules) (Google Front End proxy ranges `35.191.0.0/16` and `130.211.0.0/22`)
- [AWS, *Subnet route tables*](https://docs.aws.amazon.com/vpc/latest/userguide/subnet-route-tables.html) (routes more specific than the local route: whole-subnet destination; NAT gateway, network interface or Gateway Load Balancer endpoint), [*Example routing options: routing for a middlebox appliance*](https://docs.aws.amazon.com/vpc/latest/userguide/route-table-options.html#route-tables-appliance-routing) (Network Firewall endpoint, appliance considerations, security groups by address, no same-subnet inspection), [*Replace or restore the target for a local route*](https://docs.aws.amazon.com/vpc/latest/userguide/replace-local-route-target.html); [AWS What's New, August 2021: routing enhancements for appliances between subnets](https://aws.amazon.com/about-aws/whats-new/2021/08/amazon-vpc-subnets)
- [Microsoft Learn, *Virtual network traffic routing*: routing example](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-networks-udr-overview#routing-example) (a user-defined route for the VNet range to a virtual appliance makes the system route Invalid; appliance in its own subnet); [Google Cloud, *Routes*](https://docs.cloud.google.com/vpc/docs/routes) (no static route that matches or fits within a subnet route unless hybrid subnet routing; policy-based routes first, next hop an internal passthrough Network Load Balancer)
- [Elastic Load Balancing, *Update the security groups for your Network Load Balancer*](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/load-balancer-security-groups.html) (groups only at creation, target rules referencing the load balancer's group work with client IP preservation, health checks subject to outbound rules, PrivateLink setting), [*Register targets: target security groups*](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/target-group-register-targets.html); [AWS What's New, 10 August 2023: Network Load Balancer supports security groups](https://aws.amazon.com/about-aws/whats-new/2023/08/network-load-balancer-supports-security-groups); [*Security groups for your Application Load Balancer*](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/load-balancer-update-security-groups.html)
- [Elastic Load Balancing, *How Elastic Load Balancing works*](https://docs.aws.amazon.com/elasticloadbalancing/latest/userguide/how-elastic-load-balancing-works.html) (cross-zone example 10% / 25% / 6.25%; ALB always on at load balancer level, NLB and GWLB off by default); [*Listeners for your Network Load Balancers*](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/load-balancer-listeners.html) (TLS listener offload; TCP listener on 443 passes encrypted traffic through); [*Target groups for your Network Load Balancers*](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/load-balancer-target-groups.html) (TLS target groups, certificates not validated; `preserve_client_ip.enabled` defaults); [*Target groups for your Application Load Balancers*](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/load-balancer-target-groups.html) (HTTPS target groups)
- [Microsoft Learn, *Overview of TLS termination and end to end TLS with Application Gateway*](https://learn.microsoft.com/en-us/azure/application-gateway/ssl-overview); [*What is Azure Load Balancer?*](https://learn.microsoft.com/en-us/azure/load-balancer/load-balancer-overview) (layer 4)
- [Amazon Route 53, *Failover routing*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/routing-policy-failover.html) and [*Active-active and active-passive failover*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/dns-failover-types.html); [Microsoft Learn, *How Traffic Manager works*](https://learn.microsoft.com/en-us/azure/traffic-manager/traffic-manager-how-it-works) (works at the DNS level, not a proxy, TTL trade-off, 0 seconds minimum); [*Traffic acceleration - Azure Front Door*](https://learn.microsoft.com/en-us/azure/frontdoor/front-door-traffic-acceleration) (split TCP; Standard and Premium unicast with point of presence chosen at DNS resolution; classic anycast, retiring 31 March 2027); [Google Cloud, *Cloud Load Balancing overview*](https://docs.cloud.google.com/load-balancing/docs/load-balancing-overview) (single anycast IP address, automatic multi-region failover, passthrough with direct server return) and [*External Application Load Balancer overview*](https://docs.cloud.google.com/load-balancing/docs/https) (no DNS-based load balancing required)
- Quotas, as read on 25 December 2026: [AWS *Site-to-Site VPN quotas*](https://docs.aws.amazon.com/vpn/latest/s2svpn/vpn-limits.html) (1.25 Gbps and 140,000 packets per second per standard tunnel, 5 Gbps large-bandwidth tunnel, ECMP on a transit gateway); [AWS *Amazon VPC quotas*](https://docs.aws.amazon.com/vpc/latest/userguide/amazon-vpc-limits.html) (60 rules per group per direction, 5 groups per interface up to 16, 1,000 product; 500 routes per table up to 1,000; 100 propagated routes; 1,024 DNS packets per second per network interface); [*Amazon DNS server*](https://docs.aws.amazon.com/vpc/latest/userguide/AmazonDNS-concepts.html) (Resolver rejects traffic over the quota); [*NAT gateway basics*](https://docs.aws.amazon.com/vpc/latest/userguide/nat-gateway-basics.html) (5 to 100 Gbps, 1 to 10 million packets per second) and [*CloudWatch metrics for NAT gateways*](https://docs.aws.amazon.com/vpc/latest/userguide/metrics-dimensions-nat-gateway.html) (`ErrorPortAllocation`); [*AWS Transit Gateway quotas*](https://docs.aws.amazon.com/vpc/latest/tgw/transit-gateway-quotas.html) (100 Gbps each direction and 7,500,000 packets per second per VPC attachment per Availability Zone); [*Amazon EC2 instance network bandwidth*](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/ec2-instance-network-bandwidth.html) (5 Gbps single flow outside a cluster placement group, 10 Gbps inside)
- Quotas, as read on 25 December 2026: [Microsoft Learn, *Azure networking limits*](https://learn.microsoft.com/en-us/azure/azure-resource-manager/management/azure-subscription-service-limits#azure-networking-limits) (2,000 rules per NSG, 5,000 NSGs, 500,000 concurrent flows per NIC); [*Virtual machine network bandwidth*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-machine-network-throughput) (recommended connection limits per VM size); [*About VPN Gateway SKUs*](https://learn.microsoft.com/en-us/azure/vpn-gateway/about-gateway-skus) (tunnels and aggregate throughput benchmarks per size); [*Source Network Address Translation with NAT gateway*](https://learn.microsoft.com/en-us/azure/nat-gateway/nat-gateway-snat) (64,512 ports per address, 16 addresses); [Google Cloud, *Cloud VPN quotas and limits*](https://docs.cloud.google.com/network-connectivity/docs/vpn/quotas) (250,000 packets per second per tunnel, about 1 to 3 Gbps); [*Cloud NAT ports and addresses*](https://docs.cloud.google.com/nat/docs/ports-and-addresses) (64,512 ports per address; default minimum 64 static, 32 dynamic; ports per VM limit connections per destination); [*VPC quotas and limits*](https://docs.cloud.google.com/vpc/docs/quota) (10-minute idle TCP, 3 Gbps single flow to an external address, static route quotas)
- [Elastic Load Balancing, *Edit target group attributes for your Network Load Balancer*](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/edit-target-group-attributes.html): client IP preservation defaults, proxy protocol v2; [the PROXY protocol specification](https://www.haproxy.org/download/2.9/doc/proxy-protocol.txt) (v1 line, 12-byte v2 signature)
- AWS, Azure and Google Cloud documentation on site-to-site VPN and Direct Connect, ExpressRoute and Cloud Interconnect: BGP-based hybrid connectivity
- Werner Vogels, [*Farewell EC2-Classic, it's been swell*](https://www.allthingsdistributed.com/2023/09/farewell-ec2-classic.html), All Things Distributed, 1 September 2023 (the 2006 flat 10.0.0.0/8 network shared with other customers; security groups and public addresses at launch; VPC by 2013; last Classic instance shut down 15 August 2023)
- Jeff Barr, [*Introducing Amazon Virtual Private Cloud (VPC)*](https://aws.amazon.com/blogs/aws/introducing-amazon-virtual-private-cloud-vpc/), AWS News Blog, 25 August 2009 (limited beta; IPsec VPN to the customer's network; internet-bound traffic sent across that VPN; no internet-facing addresses; security groups not supported at first; VPN requirements)
- Jeff Barr, [*A New Approach to Amazon EC2 Networking*](https://aws.amazon.com/blogs/aws/new-approach-amazon-ec2-networking/), AWS News Blog, 14 March 2011 (route tables, internet gateway, network ACLs, security groups with outbound rules in a VPC, Elastic IP addresses, NAT instances, VPCs without a VPN)
- Jeff Barr, [*New – Managed NAT (Network Address Translation) Gateway for AWS*](https://aws.amazon.com/blogs/aws/new-managed-nat-network-address-translation-gateway-for-aws/), AWS News Blog, 17 December 2015 (replaces customer-run clusters of NAT instances; built-in redundancy; up to 10 Gbps at launch)
- Jeff Barr, [*New Features for Amazon EC2: Elastic Load Balancing, Auto Scaling, and Amazon CloudWatch*](https://aws.amazon.com/blogs/aws/new-aws-load-balancing-automatic-scaling-and-cloud-monitoring-services/), AWS News Blog, 18 May 2009
- Jeff Barr, [*New VPC Peering for the Amazon Virtual Private Cloud*](https://aws.amazon.com/blogs/aws/new-vpc-peering-for-the-amazon-virtual-private-cloud/), AWS News Blog, 26 March 2014 (same-Region peering, same or different accounts, 50 peerings per VPC at launch, not transitive, cross-Region planned)
- Jeff Barr, [*New – Use an AWS Transit Gateway to Simplify Your Network Architecture*](https://aws.amazon.com/blogs/aws/new-use-an-aws-transit-gateway-to-simplify-your-network-architecture/), AWS News Blog, 26 November 2018 (point-to-point connections grow quickly; hub-and-spoke; 5,000 VPCs and 50 Gbit/s bursty per attachment at launch; VPN at launch, Direct Connect planned for early 2019)
- Daniel Firestone (Microsoft), [*VFP: A Virtual Switch Platform for Host SDN in the Public Cloud*](https://www.usenix.org/conference/nsdi17/technical-sessions/presentation/firestone), 14th Symposium on Networked Systems Design and Implementation, Boston, March 2017 (abstract: deployed on more than 1 million hosts for over 4 years)
- AWS, [*The Security Design of the AWS Nitro System: The components of the Nitro System*](https://docs.aws.amazon.com/whitepapers/latest/security-design-of-aws-nitro-system/the-components-of-the-nitro-system.html) (Nitro Card hardware designed by Annapurna Labs, acquired by Amazon in 2015)
- Microsoft Learn, [*Default outbound access in Azure*](https://learn.microsoft.com/en-us/azure/virtual-network/ip-services/default-outbound-access) (private subnets by default for new virtual networks with the API version released after 31 March 2026)
