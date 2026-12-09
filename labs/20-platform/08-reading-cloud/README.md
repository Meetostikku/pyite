# Public cloud networking: AWS, Azure, Google Cloud

When you start a virtual machine in a public cloud, it gets an `eth0`, an Internet Protocol (IP) address, a default route and a Domain Name System (DNS) server, and from inside it looks like any Linux host from `platform-linux-stack`. Everything beyond that interface is different. There is no switch you can log in to, no Spanning Tree, no broadcast domain, and the "router" at `.1` is a fiction maintained by the cloud's software. The rules that decide where a packet goes and whether it is allowed live in objects you configure through an Application Programming Interface (API): route tables, security groups, network access control lists, gateways.

This reading explains those objects for the three largest clouds: Amazon Web Services (AWS), Microsoft Azure and Google Cloud. They share one design idea and differ in a dozen details that cause real outages when people move between them. PYITE can't run a cloud inside its virtual machine, so this is a reading; the facts come from each provider's official documentation, named in the Reference list, and the commands are described rather than their output pasted.

## Concepts for this lesson

- **The virtual network.** AWS calls it a Virtual Private Cloud (VPC), Azure a virtual network (VNet), and Google Cloud also a VPC network. It is a private address space you choose (for example `10.20.0.0/16`), owned by your account, isolated from every other customer.
- **Subnets.** You carve the address space into subnets. Where a subnet lives differs: an AWS subnet sits in one Availability Zone (one data center group), an Azure subnet spans the whole region, and a Google Cloud subnet is regional while the VPC network itself is *global*, spanning every region.
- **The network interface.** Each VM has one or more virtual network interfaces (AWS calls them elastic network interfaces; Azure, network interfaces; Google Cloud, network interfaces). Security rules, private addresses and public addresses attach to the interface, not to the VM.
- **The control plane is an API.** You never configure a box. You call the cloud's API (from the web console, the command-line interface (CLI), or Terraform), and the provider's software-defined networking (SDN) programs the hosts that run your VMs.
- **Reserved addresses.** The cloud keeps a few addresses in every subnet. AWS and Azure reserve five (the network address, `.1` for the gateway, `.2` and `.3` for DNS and future use, and the last address); Google Cloud reserves four (network, gateway `.1`, the second-to-last and the broadcast address). A `/28` subnet therefore gives you 11 usable addresses in AWS, not 14.

## A network with no layer 2

On a physical Local Area Network (LAN), or the Linux bridge from `platform-linux-namespaces`, hosts find each other by broadcasting Address Resolution Protocol (ARP) requests, and switches learn Media Access Control (MAC) addresses by watching traffic. A cloud network does neither. Each VM's virtual Network Interface Card (NIC) is a port on a software switch in the host's hypervisor (the AWS Nitro system, Azure's Virtual Filtering Platform, Google's Andromeda). The provider already knows every VM's addresses, because it assigned them, so the host's software answers ARP itself and forwards each packet by looking up the destination address in a mapping service, then encapsulates it across the provider's physical network with the destination VM's host as the outer destination address.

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
  - text: "Because the subnet uses broadcast to find neighbours"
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

Every cloud gives a virtual network a set of routes that always exist (a route for the network's own address space, so all subnets reach each other) and lets you add your own. Each chooses the route by longest prefix match first, as you'd expect from `ip route get`, but the tie-breakers and the attachment point differ.

| | AWS | Azure | Google Cloud |
|---|---|---|---|
| Attached to | A subnet (each subnet has exactly one route table) | A subnet (a route table can serve many) | The whole VPC network; routes can be limited to VMs with a network tag |
| Built-in routes | `local` route for the VPC range | System routes: VNet range, `0.0.0.0/0` to Internet, some reserved ranges set to None | Subnet routes and a default route to the internet gateway |
| Your routes | Static routes, propagated routes from a Virtual Private Network (VPN) or Direct Connect | User-defined routes; routes learned with Border Gateway Protocol (BGP) from gateways | Custom static routes; dynamic routes via Cloud Router (BGP) |
| Tie-break after prefix length | Static over propagated | User-defined over BGP over system | Lower priority number wins |
| Next-hop types | Internet gateway, NAT gateway, network interface, peering, Transit Gateway, virtual private gateway | Virtual network gateway, VNet, Internet, virtual appliance (an IP address), None | Default internet gateway, instance, internal IP address, VPN tunnel, internal load balancer |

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

Clouds filter traffic at two places, and the difference between them is the difference you learned in `services-acls` between a stateless list and a stateful `nftables` filter.

```mermaid
flowchart LR
  NET["traffic arriving<br/>at the subnet"] --> NACL["AWS network ACL<br/>stateless, per subnet"]
  NACL --> SG["security group<br/>stateful, per interface"]
  SG --> VM["VM eth0"]
```

- **Stateful rules** remember connections, exactly like `ct state established,related accept`. If a rule allows an outbound Transmission Control Protocol (TCP) connection with destination port 443, the replies are allowed automatically.
- **Stateless rules** judge each packet on its own. Allowing outbound port 443 is not enough; you must also allow the replies, which arrive with destination ports in the client's ephemeral range (1024–65535 covers every operating system).

The **ephemeral range** is the block of ports an operating system picks source ports from for outgoing connections: 32768–60999 in the Linux kernel's default `ip_local_port_range`, 49152–65535 on Windows Server 2008 and later and on macOS. AWS documents that a NAT gateway, Elastic Load Balancing and Lambda all use 1024–65535, which is why its guidance is to open that whole block for the reply rule. A network ACL that allows only 32768–65535 (the range AWS uses in its own example) works for Linux clients and silently drops replies on lower ports to connections made through a NAT gateway or a load balancer.

```show
title: A stateless ACL drops the reply
text: A VM at 10.20.1.10 opens HTTPS with destination server 203.0.113.80. The AWS network ACL allows TCP 443 outbound and inbound only; the security group allows outbound.
simplifies: The ACL and security group are drawn as two boxes in the path.
stage:
  nodes:
    vm: {at: [100, 220], kind: host, label: VM 10.20.1.10}
    sg: {at: [350, 220], kind: switch, label: security group}
    acl: {at: [600, 220], kind: switch, label: network ACL}
    srv: {at: [900, 220], kind: host, label: server 203.0.113.80}
  links: [vm-sg, sg-acl, acl-srv]
simulate:
  - caption: The request leaves with destination port 443. The security group records the connection; the ACL's outbound rule allows port 443.
    send: [{path: [vm, sg, acl, srv], label: SYN dst port 443, color: "#e8590c", pdu: {proto: TCP, Src port: "51514", Dst port: "443", Flags: SYN}}]
  - caption: The reply comes back with source port 443 and destination port 51514. The stateless ACL has no inbound rule for 51514, so it drops it.
    send: [{from: srv, to: acl, label: SYN-ACK dst port 51514, color: "#c2255c", drop: no inbound rule for 51514, pdu: {proto: TCP, Src port: "443", Dst port: "51514", Flags: SYN-ACK}}]
  - caption: Add an inbound ACL rule for TCP 1024-65535. The security group, being stateful, never needed one.
    send: [{path: [srv, acl, sg, vm], label: SYN-ACK, color: "#2b8a3e"}]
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

<details class="deeper"><summary>Going deeper: how a stateful cloud filter tracks connections</summary>

"Stateful" means the host keeps a connection table beside the rules, as Linux's conntrack does. AWS documents its version in detail, and the same ideas apply to the other two clouds:

- **What is tracked.** Internet Control Message Protocol (ICMP) traffic is always tracked. A TCP or User Datagram Protocol (UDP) flow is *not* tracked when a rule allows it from or to all addresses (`0.0.0.0/0` or `::/0`) and a rule in the other direction allows all response traffic on any port; replies are then allowed by that rule, not by tracking. Everything else is tracked, and so is every connection made through a NAT gateway, a Network Load Balancer and a few other AWS services.
- **Rule changes don't cut tracked connections.** Removing an allow rule stops new connections, but a tracked connection keeps working until it times out. An *untracked* flow is cut the moment the rule that allows it goes. So the same rule change can drop one Secure Shell (SSH) session and leave another open, depending on how narrow the original rule was. Network ACLs, being stateless, cut traffic at once.
- **Idle timeouts**, configurable per network interface. For an established TCP connection AWS documents a default of 432,000 seconds (5 days) on most instance types, and 350 seconds on the newest (Nitro v6) types. A UDP flow seen in one direction or one request and reply times out after 30 seconds by default; a UDP "stream" with more exchanges after 180 seconds.
- **Table size.** Each instance type has a maximum number of tracked connections. When it's reached, packets of new connections are dropped; the Elastic Network Adapter (ENA) network performance metric `conntrack_allowance_exceeded` counts them.

Azure documents the same behaviour for network security groups: a flow record makes the rules stateful, and removing a rule affects only new connections. Google Cloud firewall rules are stateful too, and you cannot write a rule that denies the reply traffic of an allowed connection.

</details>

An Azure network security group attached to both a subnet and a network interface is evaluated twice: for inbound traffic the subnet's group first and then the interface's, for outbound traffic in the reverse order. Traffic must be allowed by both, which is a frequent source of "I opened the port and it's still blocked".

Every NSG also carries default rules at the bottom of its priority range, which you can override with your own lower numbers but can't delete. Inbound: `AllowVNetInBound` (65000), `AllowAzureLoadBalancerInBound` (65001) and `DenyAllInBound` (65500); outbound: `AllowVnetOutBound` (65000), `AllowInternetOutBound` (65001) and `DenyAllOutBound` (65500). The trap is the **`VirtualNetwork` service tag** used by the first rule: it means not only the VNet's own range but also peered VNets and on-premises prefixes learned through a VPN or ExpressRoute gateway. Out of the box, then, every peered network and the whole on-premises estate can reach every port on every VM. Segmentation starts with a deny rule whose priority number is lower than 65000, so it is evaluated first.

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

Follow the source address of two packets leaving that VPC:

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

Google Cloud works the same way in principle: an external IP address on a VM is a one-to-one NAT the VM never sees, and Cloud NAT gives private VMs outbound access. Cloud NAT is not a box in the path; it is configuration programmed into each host by Andromeda. Azure has public IP addresses, NAT Gateway and outbound rules on its load balancer. Azure also had **default outbound access**: VMs with no explicit outbound method still reached the internet through an address Azure chose. Microsoft has retired that for new virtual networks; according to its *Default outbound access* documentation, subnets in virtual networks created with API versions after 31 March 2026 are private by default, so new designs need an explicit NAT Gateway, public IP or load balancer outbound rule.

<details class="deeper"><summary>Going deeper: the limits of a NAT gateway</summary>

A many-to-one NAT has a finite number of source ports per public address, so it has a documented ceiling. AWS states that each IPv4 address on a NAT gateway supports up to 55,000 simultaneous connections to *each unique destination* (destination address, port and protocol), and that a NAT gateway can hold up to 8 addresses. A fleet of private VMs all talking to one busy API endpoint reaches that long before total traffic is high. When it does, new connections fail; the fix AWS documents is more addresses on the gateway, more gateways, or fewer connections.

The NAT gateway also has an **idle timeout**: AWS documents that a connection idle for 350 seconds or more times out, and that the gateway then answers any further packet on it with a TCP reset rather than a normal close. Applications with long idle pools should send TCP keepalives more often than that. Azure NAT Gateway and Google Cloud NAT have their own port and idle-timeout limits; check each provider's current page rather than carrying the AWS numbers over.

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

| Job | AWS | Azure | Google Cloud |
|---|---|---|---|
| Layer 4, passes the client's address through | Network Load Balancer | Azure Load Balancer | Passthrough Network Load Balancer |
| Layer 7 Hypertext Transfer Protocol (HTTP) and HTTP Secure (HTTPS) proxy, regional | Application Load Balancer | Application Gateway | Regional Application Load Balancer |
| Layer 7, global anycast | Amazon CloudFront, a content delivery network (CDN), in front of a load balancer | Front Door | Global external Application Load Balancer |
| Steering traffic through firewall appliances | Gateway Load Balancer (Geneve, User Datagram Protocol (UDP) port 6081) | Gateway Load Balancer | Third-party appliances behind internal passthrough load balancers |

The layer 4 versus layer 7 choice is the one that changes what backends see. A Layer 7 load balancer terminates the client's TCP and Transport Layer Security (TLS) connection and opens a new one to the backend, so the backend sees the load balancer's address as the source and must read the client's address from the `X-Forwarded-For` header. A passthrough load balancer rewrites only the destination, so the backend sees the real client address, and its security rules must allow the clients, not just the load balancer.

Health checks are the other half of a load balancer, and they come from somewhere specific. All of an Azure Load Balancer's IPv4 probes come from `168.63.129.16`, which the `AzureLoadBalancer` service tag (and the default NSG rule above) allows; Microsoft documents that if you don't allow that address, the probe fails and the backend is marked down. Google Cloud's health checks for most load balancer types come from `35.191.0.0/16`, which your firewall rules must allow. On AWS, a network ACL that denies all traffic from `0.0.0.0/0` or from the subnet's own range stops the load balancer's health checks. In each case, "all backends unhealthy" right after a firewall change is the first sign.

<details class="deeper"><summary>Going deeper: keeping the client address through a proxy</summary>

When a load balancer must proxy (terminate TCP) but the backend still needs the client's address for something other than HTTP (a mail server, a database proxy, a TLS service that terminates itself), the **PROXY protocol** carries it. The load balancer sends a short header at the very start of the TCP connection to the backend, before any application data. Version 1 is one line of text, for example `PROXY TCP4 198.51.100.7 10.20.2.30 51514 443`; version 2 is a binary header that starts with a fixed 12-byte signature. The backend must be configured to expect it: the specification says a receiver must not guess whether a header is present, and a server that isn't expecting one treats it as a malformed request (AWS warns that health checks then fail, for example with HTTP 400).

AWS Network Load Balancers preserve the client address by default for instance targets and for UDP, but not for IP-address targets with TCP or TLS; there you enable client address preservation (only possible when the target is in the same or a peered VPC) or turn on PROXY protocol version 2. A layer 7 load balancer uses `X-Forwarded-For` (and `X-Forwarded-Proto`, `X-Forwarded-Port`) instead, and a backend should trust those headers only from the load balancer's addresses, because any client can send its own.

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

## Peering, transit and hybrid connections

**Peering** connects two virtual networks so their private addresses route directly over the provider's backbone. All three clouds have it, and all three make it **non-transitive**: if A peers with B and B peers with C, A cannot reach C through B. Peered networks also must not have overlapping address ranges. This is deliberate, keeping each peering a simple, predictable pair of routes, but with 50 networks a full mesh needs 1,225 peerings.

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

To reach on-premises networks, each cloud offers an Internet Protocol Security (IPsec) site-to-site VPN and a private circuit (AWS Direct Connect, Azure ExpressRoute, Google Cloud Interconnect). Both use BGP to exchange routes with your routers, so what you learned in the BGP module applies directly: autonomous system (AS) numbers, prefix limits, and path attributes that steer traffic between two links.

| Difference that bites | AWS | Azure | Google Cloud |
|---|---|---|---|
| Scope of the network | Region | Region | Global (subnets regional) |
| Default Maximum Transmission Unit (MTU) inside the network | 9,001 (1,500 via the internet gateway) | 1,500 | 1,460, configurable |
| DNS resolver address | VPC base + 2, and `169.254.169.253` | `168.63.129.16` | `169.254.169.254` (metadata server) |
| Instance metadata | `169.254.169.254` | `169.254.169.254` | `169.254.169.254` |

The MTU row matters: a Google Cloud VM sends with a 1,460-byte MTU by default, and a VPN or appliance designed for 1,500 bytes elsewhere can black-hole larger packets if Path MTU Discovery (PMTUD) is blocked.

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

Inside the VM, every tool from `platform-linux-stack` still works on your side of the virtual NIC. Beyond it, you use the cloud's APIs.

| Question | Linux | AWS | Azure | Google Cloud |
|---|---|---|---|---|
| What routes apply? | `ip route get` | `aws ec2 describe-route-tables` | `az network nic show-effective-route-table` | `gcloud compute routes list` |
| What filters apply? | `nft list ruleset` | `aws ec2 describe-security-groups`, `describe-network-acls` | `az network nic list-effective-nsg` | `gcloud compute firewall-rules list` |
| Would this packet be allowed and where would it go? | `ip route get`, `nft` counters | Reachability Analyzer | Network Watcher IP flow verify and next hop | Connectivity Tests |
| Which flows happened? | `conntrack -L` | VPC Flow Logs | VNet flow logs | VPC Flow Logs |
| Capture packets | `tcpdump` | Traffic Mirroring | Network Watcher packet capture | Packet Mirroring |

The "effective" commands and analysers matter because they combine every rule source (subnet and interface groups, system and custom routes) into the answer the platform actually applies, which is what you'd otherwise reconstruct by hand.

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
    why: "It analyses routes and filters along the path, like Azure IP flow verify."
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

## What goes wrong and how you'd see it

| Symptom | Likely cause | What to check |
|---|---|---|
| Outbound connections work, replies never arrive (AWS) | Network ACL allows the request port but not the ephemeral reply ports | Network ACL inbound rules; flow log `REJECT` entries |
| A firewall VM forwards nothing | Source/destination check or IP forwarding still enabled on its interface | Interface settings, then the route table pointing at it |
| Cluster failover moves the address but clients still go to the old node | Gratuitous ARP has no effect in a cloud | Use the API to move the address, or a load balancer |
| VPC A reaches B, B reaches C, A can't reach C | Peering is not transitive | Add a transit hub or a direct peering |
| New Azure VMs can't reach the internet | Private subnet by default; no explicit outbound method | NAT Gateway, public IP or load balancer outbound rule |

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
ports (`eth4`, `eth5`) still use `rt-main`, which is empty:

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
...
905:	from all iif eth5 blackhole
32766:	from all lookup main
32767:	from all lookup default
vrouter# ip route show table rt-public
default via 10.20.255.1 dev eth6
vrouter# ip route get 203.0.113.10 iif eth1 from 10.20.1.10
203.0.113.10 from 10.20.1.10 via 10.20.255.1 dev eth6 table rt-public
    cache iif eth1
web1# ping -c1 -W2 203.0.113.10
...
1 packets transmitted, 1 received, 0% packet loss, time 0ms
app1# ping -c1 -W2 203.0.113.10
...
1 packets transmitted, 0 received, 100% packet loss, time 0ms
```

Read the rules top down, as the kernel does. Rule 10 is the cloud's `local` route: anything for the
VPC's own `10.20.0.0/16` is looked up in `main` first, so no table can send VPC traffic elsewhere.
Rules 101 to 105 are the associations, one per VM port. Rules 901 to 905 catch whatever a VM's table
had no route for and drop it, instead of letting it fall through to `main`. `rt-public` holds a
single route, `0.0.0.0/0` to the internet gateway (`10.20.255.1`): that one route is what makes the
subnet public. `ip route get` confirms that web1's packet for the internet server is decided by
`rt-public`. web1 gets its answer; app1, in the private subnet with an empty table, gets nothing.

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

- `services-nat` and `services-acls`: source NAT with port translation, and stateless lists against stateful filters, the mechanisms behind NAT gateways, network ACLs and security groups.
- `platform-linux-namespaces`: the Linux bridge whose broadcast and MAC learning a cloud network replaces.
- `platform-docker`: published ports and source NAT on one host, the same pattern as a NAT gateway.
- `platform-reading-openshift` and `platform-kubernetes`: clusters that usually run on these clouds and add their own overlay on top.
- `dc-reading-vxlan-evpn-l2`: how a data center fabric does the address-to-host mapping with a control plane, much as a cloud's mapping service does.

## Reference

- AWS documentation, *Amazon VPC User Guide*: subnets and reserved addresses, route tables and route priority, internet gateways, NAT gateways, security groups, network ACLs, VPC peering, Transit Gateway, VPC Flow Logs, Reachability Analyzer, Traffic Mirroring; *Amazon EC2 User Guide*: network MTU (9001 within a VPC), source/destination check; *Elastic Load Balancing* guides
- Microsoft Learn, *Azure Virtual Network documentation*: VNet FAQ (no broadcast or multicast), reserved addresses, *Virtual network traffic routing* (system and user-defined routes, selection order), *Network security groups: how it works* (evaluation order and default rules), *Default outbound access*, VNet peering and gateway transit, Virtual WAN; *Azure Load Balancer*, *Application Gateway*, *Front Door*, *Network Watcher*
- Google Cloud documentation, *VPC network overview*: global networks and regional subnets, reserved addresses, MTU (1460 default), routes and priorities, *VPC firewall rules* (implied rules), *Cloud NAT overview*, VPC Network Peering, Shared VPC, Network Connectivity Center, *Cloud Load Balancing overview*, Connectivity Tests, Packet Mirroring
- [AWS, *Amazon EC2 security group connection tracking*](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/security-group-connection-tracking.html): tracked, untracked and automatically tracked flows, idle timeouts, `conntrack_allowance_exceeded`
- [AWS, *NAT gateway basics*](https://docs.aws.amazon.com/vpc/latest/userguide/nat-gateway-basics.html) and [*Troubleshoot NAT gateways*](https://docs.aws.amazon.com/vpc/latest/userguide/nat-gateway-troubleshooting.html): 55,000 connections per unique destination per address, up to 8 addresses, ports 1024–65535, 350-second idle timeout and the RST
- [AWS, *How route priority works*](https://docs.aws.amazon.com/vpc/latest/userguide/route-tables-priority.html) and [*Custom network ACLs*](https://docs.aws.amazon.com/vpc/latest/userguide/custom-network-acl.html) (ephemeral ports by client type: Elastic Load Balancing, NAT gateway and Lambda 1024–65535, Windows Server 2008 and later 49152–65535, example range 32768–65535; health checks blocked by a deny-all ACL)
- Linux default `net.ipv4.ip_local_port_range` 32768–60999 ([kernel *ip-sysctl* documentation](https://docs.kernel.org/networking/ip-sysctl.html)); macOS `net.inet.ip.portrange.first`/`.last` 49152–65535 (read with `sysctl` on macOS)
- [Microsoft Learn, *Azure network security groups overview*](https://learn.microsoft.com/en-us/azure/virtual-network/network-security-groups-overview) (default rules and priorities, flow records), [*Azure service tags overview*](https://learn.microsoft.com/en-us/azure/virtual-network/service-tags-overview) (`VirtualNetwork`, `AzureLoadBalancer`), [*Virtual network traffic routing*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-networks-udr-overview) (None next hop, selection order), [*Azure Load Balancer health probes*](https://learn.microsoft.com/en-us/azure/load-balancer/load-balancer-custom-probe-overview) (probe source `168.63.129.16`)
- [Google Cloud, *VPC firewall rules*](https://docs.cloud.google.com/firewall/docs/firewalls) (deny wins ties, metadata server exempt, stateful) and [*Health checks overview*](https://docs.cloud.google.com/load-balancing/docs/health-check-concepts) (`35.191.0.0/16`)
- [Elastic Load Balancing, *Edit target group attributes for your Network Load Balancer*](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/edit-target-group-attributes.html): client IP preservation defaults, proxy protocol v2; [the PROXY protocol specification](https://www.haproxy.org/download/2.9/doc/proxy-protocol.txt) (v1 line, 12-byte v2 signature)
- AWS, Azure and Google Cloud documentation on site-to-site VPN and Direct Connect, ExpressRoute and Cloud Interconnect: BGP-based hybrid connectivity
