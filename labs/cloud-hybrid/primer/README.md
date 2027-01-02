# VPN and private circuits: reaching the cloud from your data center

## Introduction

**What it is, and the problem it solves.** Your applications run in two places: servers in your own data center, and virtual machines in a Virtual Private Cloud (VPC). They
need to talk to each other privately, with addresses from your own plan, as if the cloud were one more site
on your network. That is a **hybrid network**, and there are two ways to build its link: a Virtual Private Network (VPN) over the Internet, or a private circuit. Either way, the
cloud becomes one more place your routers exchange routes with, and the lesson below is about choosing and
building that link.

**Where it came from.** At Amazon Web Services (AWS) the VPN came first, and the circuit two years later. Amazon announced its Virtual Private Cloud on August
26, 2009, as a limited beta, describing it as "a secure and seamless bridge" between a company's existing
infrastructure and AWS, joined by a VPN connection ([AWS, *Introducing Amazon Virtual Private
Cloud*](https://aws.amazon.com/about-aws/whats-new/2009/08/26/introducing-amazon-virtual-private-cloud)).
Direct Connect followed on August 3, 2011, so that enterprises could "bypass the public Internet when
connecting to AWS", with a single location at first, Equinix's colocation facility in Ashburn, Virginia
([AWS, *Announcing AWS Direct Connect*](https://aws.amazon.com/about-aws/whats-new/2011/08/03/Announcing-AWS-Direct-Connect)).
Microsoft made ExpressRoute available on May 12, 2014, through partners such as AT&T, Equinix and Level 3
([Microsoft, May 12, 2014](https://news.microsoft.com/source/2014/05/12/microsoft-helps-enterprises-embrace-mobile-first-cloud-first-world/)).
Under every one of them sits the same routing protocol, the Border Gateway Protocol (BGP), which dates from 1989.

BGP itself was designed in 1989 by Kirk Lougheed of Cisco and Yakov Rekhter of International Business Machines (IBM), who
sketched it over lunch at an Internet Engineering Task Force (IETF) meeting
([Computer History Museum, *The Two-Napkin Protocol*](https://computerhistory.org/blog/the-two-napkin-protocol/)).
Their Request for Comments (RFC) 1105 is from June 1989.

**Where it's used today.** Each of the three clouds this module compares sells both kinds of link today: AWS
has Site-to-Site VPN and Direct Connect, Azure has VPN Gateway and ExpressRoute, and Google Cloud has Cloud VPN
and Cloud Interconnect (AWS, *How AWS Site-to-Site VPN works* and *What is Direct Connect?*; Microsoft Learn,
*About Azure VPN Gateway* and *ExpressRoute circuits and peering*; Google Cloud, *Cloud VPN overview* and
*Cloud Interconnect key terms*). Part 4 compares them.

**Where this lesson fits.** This primer opens the module "VPN and private circuits", which follows the
module "Transit at scale" (`cloud-transit`). The next reading,
`cloud-hybrid-reading-circuits`, takes a circuit apart on the wire. The series `cloud-hybrid-dc` then builds it
all on one data center: `vpn-two-tunnels` and `vpn-failover` for the VPN, `direct-connect`, `dx-vpn-backup`,
`dx-traffic-engineering` and `allowed-prefixes` for the circuits. `cloud-hybrid-troubleshooting` closes the
module.

## Before you start

This module joins a data center to a cloud network. It leans on four earlier lessons and doesn't teach them
again:

- `wan-ipsec`: an Internet Protocol Security (IPsec) tunnel negotiated with the Internet Key Exchange
  (IKE), and BGP running over a route-based tunnel.
- `inet-multihoming-te`: one network with two upstream links, and the BGP tools that steer traffic
  between them (longer prefixes, AS path prepending, local preference).
- `inet-session-hardening`: protecting a BGP session (TCP authentication with a shared key, prefix limits).
- `platform-cloud-connect-hybrid-vpn`: one site-to-site VPN into a cloud hub, built by hand with strongSwan
  (the IPsec software) and FRR (the routing software).

From the cloud side you need a VPC, an Availability Zone, a route table and a transit
gateway, as `platform-reading-cloud` and `platform-cloud-connect-transit` teach them. Part 5 also uses OpenTofu
and the labs' mock of the cloud's API, which the cloud area's primer introduces.

## The big picture

There are two ways to build a hybrid network's link. The first is a **Virtual Private Network (VPN)** over the Internet: an encrypted tunnel from a router you
own to an endpoint the cloud runs. You can set it up in an afternoon, it costs little, and it rides on
whatever path the Internet gives you that day. The second is a **private circuit**: a cable from your
router to the provider's router in a shared building, carrying your traffic on a path that never touches
the public Internet. It takes far longer to order, because someone has to install a cable, and it is billed
by the hour for the port as well as for the data, but its path and capacity don't change with the
Internet's weather.

Both carry BGP. Whichever you choose, your router and the provider's router exchange routes with BGP, so
everything you know about sessions, prefixes and path attributes applies on both.

```show
title: "Two ways from the data center to the VPC"
text: "Simulated: one packet from a server in the data center to a VM in the VPC, first through a VPN tunnel across the Internet, then over a private circuit."
simplifies: "The Internet is one box and the provider's network behind its edge routers is one link. Real VPNs have two tunnels and real circuits are usually two, as the Parts below explain."
stage:
  nodes:
    srv: {at: [60, 200], kind: server, label: "server 10.50.1.10"}
    edge: {at: [260, 200], kind: router, label: "your edge router"}
    inet: {at: [500, 60], kind: cloud, label: "the Internet"}
    vpn: {at: [740, 60], kind: gateway, label: "cloud VPN endpoint"}
    colo: {at: [500, 340], kind: router, label: "provider circuit router"}
    hub: {at: [740, 200], kind: router, label: "cloud hub"}
    vm: {at: [940, 200], kind: host, label: "VM 10.1.1.10"}
  links: [srv-edge, edge-inet, inet-vpn, vpn-hub, edge-colo, colo-hub, hub-vm]
simulate:
  - caption: "Over a VPN, your edge router encrypts the packet with IPsec's Encapsulating Security Payload (ESP) and wraps it in a new header addressed to the cloud's public VPN endpoint. The Internet sees only the two public addresses."
    send: [{path: [srv, edge, inet, vpn], label: "ESP, encrypted", color: "#e8590c"}]
  - caption: "The endpoint decrypts it and hands the original packet, still from 10.50.1.10, to the cloud's hub, which routes it to the VM."
    send: [{path: [vpn, hub, vm], label: "to 10.1.1.10", color: "#e8590c"}]
  - caption: "Over a private circuit, the same packet goes unencrypted on a cable to the provider's router in a shared building, tagged with the VLAN of your virtual interface."
    send: [{path: [srv, edge, colo], label: "VLAN-tagged", color: "#e8590c"}]
  - caption: "The provider's router forwards it into the cloud's network and on to the VM. The Internet was never on the path, so its delay and loss don't apply."
    send: [{path: [colo, hub, vm], label: "to 10.1.1.10", color: "#e8590c"}]
```

## Concepts for this lesson

- **Customer router and provider router.** Every hybrid link has two ends. Yours is a router you configure
  (the providers call it the customer gateway device, or the customer edge). Theirs is a router or VPN
  endpoint the provider runs and you never log in to. You see it only through the settings the provider
  publishes and the BGP session it brings up with you.
- **Tunnel.** A packet carried inside another packet. In an IPsec VPN, your private packet is encrypted and
  carried inside a packet between two public addresses, so it can cross the Internet without anyone reading
  or changing it.
- **Private circuit.** A physical Ethernet connection between your router and the provider's, usually made
  in a **colocation facility** (a building where many networks rent space and run cables to each other).
  AWS calls it Direct Connect, Azure ExpressRoute and Google Cloud Interconnect.
- **Virtual Local Area Network (VLAN) tag.** A 4-byte field in an Ethernet frame, defined by IEEE 802.1Q,
  that says which logical network the frame belongs to (`switching-vlans` teaches it). One physical port
  can carry many logical connections, one VLAN each. Private circuits use exactly this. AWS calls each logical
  connection a virtual interface (Part 3), and requires its tag to be between 1 and 4094 and to comply with the
  802.1Q standard
  ([AWS, *Direct Connect virtual interfaces*](https://docs.aws.amazon.com/directconnect/latest/UserGuide/WorkingWithVirtualInterfaces.html)).
- **Autonomous System Number (ASN).** The number that identifies one side of a BGP session. Both ends of a
  hybrid link need different ones. Providers have a default for their side and let you choose a private
  ASN for yours.
- **Private ASN.** A number set aside so that networks can run BGP without registering an ASN, the way
  private addresses let them number hosts without registering addresses.
  - RFC 6996 gives two blocks: a 16-bit one, 64512–65534, and a far larger 32-bit one,
    4200000000–4294967294 ([RFC 6996 §1 and §5](https://www.rfc-editor.org/rfc/rfc6996.html#section-5)).
  - Its §4 says private ASNs must be removed from AS paths before routes are advertised to the Internet.
  - The default ASN of AWS's virtual private gateway (Part 2), 64512, is the first number of the 16-bit block;
    AWS's page doesn't say why it picked that one.

## Part 1 — A VPN or a private circuit

**Why both exist.** A company moving its first applications to the cloud usually starts with a VPN: it
needs only an Internet connection and a router that speaks IPsec. As more traffic moves, two things start
to hurt. The Internet path changes without warning, so latency moves with it. And each tunnel has a
capacity limit the provider sets. A private circuit trades setup time and a port charge for a fixed path
that no Internet router is on.

**How they compare.** The differences that decide most designs:

| Question | Site-to-site VPN | Private circuit |
|---|---|---|
| What carries it | the Internet, any path | a cable in a colocation facility, or a partner's network |
| Encrypted? | yes, IPsec | no, by default (traffic is private, not encrypted) |
| Time to set up | minutes, through the API | a port, a cross-connect and often a partner, ordered and installed first |
| Capacity | per tunnel, set by the provider | the port's speed, or what a partner sells |
| Routing | BGP inside the tunnel, or static routes | BGP on each VLAN |
| Typical role | first link, small sites, backup for a circuit | main link for steady traffic |

The capacity row has real numbers behind it: AWS documents up to 1.25 Gbps per standard Site-to-Site VPN
tunnel, while a Direct Connect port is sold at fixed Ethernet speeds such as 1, 10, 100 and 400 Gbps (AWS,
*Site-to-Site VPN quotas* and *Direct Connect quotas*). Prices change by region and over time, and these labs
don't quote them.

```mermaid
flowchart TD
  Q1{"Need it today,<br/>or traffic is small?"} -->|yes| VPN["site-to-site VPN"]
  Q1 -->|no| Q2{"Steady traffic, or a<br/>fixed path needed?"}
  Q2 -->|yes| DX["private circuit"]
  Q2 -->|no| VPN
  DX --> B["add a VPN as its backup"]
```

The last box is the design most networks end with, and the one this module builds: a circuit for normal
days, a VPN for the day the circuit fails. The providers document how they prefer the circuit when both
carry the same prefix, which `cloud-hybrid-reading-circuits` takes apart.

```show
title: "The circuit carries traffic; the VPN waits"
text: "Simulated: the same prefix is learned over a private circuit and over a VPN. The circuit is preferred until it fails."
simplifies: "One prefix and one hub. How the hub ranks the two routes is in the next reading; here it is one line in the table."
stage:
  nodes:
    edge: {at: [100, 200], kind: router, label: "your edge router"}
    colo: {at: [450, 340], kind: router, label: "circuit"}
    vpn: {at: [450, 60], kind: gateway, label: "VPN tunnels"}
    hub: {at: [800, 200], kind: router, label: "cloud hub"}
  links: [edge-colo, colo-hub, edge-vpn, vpn-hub]
tables:
  "hub: routes for 10.50.0.0/16":
    columns: [via, state]
    rows:
      - [circuit, best]
      - [VPN, backup]
simulate:
  - caption: "Your edge router announces 10.50.0.0/16 over both links. The hub learns it twice and prefers the circuit."
    send: [{path: [edge, colo, hub], label: "UPDATE 10.50/16", color: "#1c7ed6"}, {path: [edge, vpn, hub], label: "UPDATE 10.50/16", color: "#1c7ed6", at: 0.3}]
  - caption: "Traffic from the VPC with destination 10.50.1.10 leaves over the circuit."
    send: [{path: [hub, colo, edge], label: "to 10.50.1.10", color: "#e8590c"}]
  - caption: "The circuit fails. Its BGP session goes down and the hub withdraws the route it learned there."
    links: {colo:hub: down}
    tables: {"hub: routes for 10.50.0.0/16": {del: [circuit], set: [[VPN, best]]}}
  - caption: "The VPN route is now the only one, so the same traffic goes through the tunnels. How fast this happens depends on how fast the session notices, the subject of the failover lab."
    send: [{path: [hub, vpn, edge], label: "to 10.50.1.10", color: "#e8590c"}]
```

**Predict.** A private circuit isn't encrypted by default. Does that make it less private than a VPN over
the Internet? Decide before you read on.

Not in the sense the word "private" is used here. A private circuit is private because no one else's
traffic, and no Internet router, is on its path. A VPN is private because it is encrypted on a shared path.
When a security policy says traffic between sites must be encrypted, a network runs IPsec over the circuit
too; this module's labs don't.

```quiz
question: "A team needs a link to their VPC by Friday and has only an Internet connection. Which link do they build, and what would they add later for steady, heavy traffic?"
choices:
  - text: "A site-to-site VPN now; a private circuit later, keeping the VPN as its backup"
    correct: true
    why: "A VPN is created through the API in minutes. A circuit needs a port and a cross-connect in a colocation facility, which must be ordered and installed first."
  - text: "A private circuit now, because it is created through the API like a VPN"
    why: "The virtual interfaces on a circuit are API objects, but the cable underneath must be ordered and installed first."
  - text: "Two VPNs, because a circuit can't carry BGP"
    why: "Private circuits carry BGP on every virtual interface; that is how both sides learn routes."
```

## Part 2 — AWS Site-to-Site VPN: two tunnels, two kinds of gateway

**The pieces.** An AWS Site-to-Site VPN connection is made of three objects you create through the
Application Programming Interface (API) (AWS, *How AWS Site-to-Site VPN works*):

| Object | Stands for | You give it |
|---|---|---|
| customer gateway | your router, as AWS knows it | its public IPv4 address and, for BGP, its ASN |
| virtual private gateway, or transit gateway | the AWS end | optionally an Amazon-side ASN; a virtual private gateway uses 64512 if you give none |
| VPN connection | the two tunnels between them | static or dynamic (BGP) routing, optional tunnel options |

A **virtual private gateway** attaches to one VPC. A **transit gateway** is the regional hub from
`platform-cloud-connect-transit`, and a VPN connection becomes one more attachment on it, next to the VPCs.

**Two tunnels, always.** Every VPN connection has two tunnels, each with its own public address on the AWS
side, ending in different Availability Zones (AWS, *Tunnel options*). AWS can then take one tunnel down for
maintenance and keep the connection up on the other, so you must configure both.

**What each tunnel has.** Each tunnel has a
`/30` of **inside addresses** from `169.254.0.0/16`, one for each end, and a pre-shared key (PSK); you can
choose them or let AWS pick. With dynamic routing, one BGP session runs over each tunnel between those inside
addresses. After you create the connection, AWS offers a configuration file for your device to download, with
each tunnel's addresses and key filled in; AWS calls it an example to adapt, not a finished configuration (AWS,
*Get started with Site-to-Site VPN*).

**Why link-local inside addresses.** The block 169.254.0.0/16 has a job of its own: RFC 3927 registered it
for *link-local* addresses, which are valid only on one link, and says a router "MUST NOT forward" a packet with such a source or destination
([RFC 3927 §2.7](https://www.rfc-editor.org/rfc/rfc3927.html#section-2.7)). A tunnel is one logical link with
exactly two ends, and its BGP session only ever talks across that link. AWS's pages don't say why it
chose this block.

```show
title: "Two tunnels, two BGP sessions, one connection"
text: "Simulated: a customer router brings up both tunnels of one VPN connection and runs BGP in each."
simplifies: "IKE's exchanges are one step per tunnel; wan-ipsec takes them apart. Addresses are this card's examples."
stage:
  nodes:
    cgw: {at: [100, 200], kind: router, label: "customer router"}
    t1: {at: [500, 60], kind: gateway, label: "tunnel 1 endpoint"}
    t2: {at: [500, 340], kind: gateway, label: "tunnel 2 endpoint"}
    tgw: {at: [880, 200], kind: router, label: "transit gateway"}
  links: [cgw-t1, cgw-t2, t1-tgw, t2-tgw]
start:
  ports: {cgw:t1: {text: down, tone: muted}, cgw:t2: {text: down, tone: muted}}
tables:
  "customer router: tunnels":
    columns: [tunnel, inside /30, BGP]
    rows: []
simulate:
  - caption: "By default your router starts IKE toward both AWS addresses. Each tunnel needs its own negotiation and its own key."
    send: [{from: cgw, to: t1, label: "IKE", color: "#1c7ed6"}, {from: cgw, to: t2, label: "IKE", color: "#1c7ed6", at: 0.3}]
    ports: {cgw:t1: {text: IPsec up, tone: ok}, cgw:t2: {text: IPsec up, tone: ok}}
  - caption: "Inside each tunnel, the two inside addresses of its /30 form a BGP session."
    send: [{from: cgw, to: t1, label: "OPEN", color: "#1c7ed6"}, {from: cgw, to: t2, label: "OPEN", color: "#1c7ed6", at: 0.3}]
    tables: {"customer router: tunnels": {set: [["1", "169.254.11.0/30", Established], ["2", "169.254.12.0/30", Established]]}}
  - caption: "Your router announces 10.50.0.0/16 on both sessions, so AWS has two paths to your network."
    send: [{path: [cgw, t1, tgw], label: "UPDATE 10.50/16", color: "#1c7ed6"}, {path: [cgw, t2, tgw], label: "UPDATE 10.50/16", color: "#1c7ed6", at: 0.3}]
  - caption: "Tunnel 2's endpoint goes down for maintenance. Its session drops and traffic stays on tunnel 1, without anyone touching your router."
    links: {cgw:t2: down}
    ports: {cgw:t2: {text: down, tone: muted}}
    tables: {"customer router: tunnels": {set: [["2", "169.254.12.0/30", Idle]]}}
```

**Which tunnel carries traffic.** Traffic from your network into AWS can use both tunnels; that is your
router's choice. Traffic from AWS toward you is AWS's choice, and here the two gateways differ (AWS, *Route
tables and Site-to-Site VPN route priority*):

- A **virtual private gateway** picks one tunnel across all the VPN connections on it as the primary
  egress path. It doesn't support Equal-Cost Multi-Path (ECMP) routing, so one tunnel's capacity is the
  limit in that direction.
- A **transit gateway** supports ECMP over VPN tunnels, so it can spread traffic over several tunnels and
  several connections, but only when the connections use dynamic routing (AWS, *Site-to-Site VPN quotas*).

**Predict.** You build two VPN connections, four tunnels in all, to a virtual private gateway, hoping for
four tunnels' worth of capacity from AWS toward your data center. What do you get?

One tunnel's worth: the virtual private gateway uses one tunnel across all its connections for that
direction. Four tunnels on a transit gateway with BGP and ECMP enabled would spread the load. This is why
the module's labs use a transit gateway, and why the first lab makes you compare the two.

**Packet size.** A tunnel adds headers, so the largest packet that fits inside is smaller than on the
Internet. AWS documents a maximum transmission unit (MTU) of 1446 bytes and a maximum segment size (MSS)
of 1406 bytes for Site-to-Site VPN, less with some algorithms, and notes that the connection doesn't
support Path MTU Discovery (AWS, *Site-to-Site VPN quotas*). The first lab clamps the MSS on your router
for exactly this reason.

**Why a missing Path MTU Discovery hurts.** Path MTU Discovery, specified in RFC 1191, lets a sender
learn the smallest MTU on its path from the "fragmentation needed" messages routers send back. When those
messages never arrive, RFC 2923 calls the result a "black hole": the sender keeps sending large packets that
vanish.

RFC 2923 also explains why the fault is hard to find: "pings and some interactive TCP connections to the destination host work", while
bulk transfers fail with the first large packet
([RFC 2923 §2.1](https://www.rfc-editor.org/rfc/rfc2923.html#section-2.1)). That is the symptom to expect on a
VPN without a clamp: an interactive session works, for example, while a large file copy hangs.

<details class="deeper"><summary>Going deeper: who wrote the standards in this Part</summary>

Where the private-use AS numbers of RFC 1930 and RFC 6996 come from is told in a fold in Part 3 of
`cloud-transit-primer`.

RFC 3927, on link-local addresses, is by S. Cheshire of Apple Computer, B. Aboba of Microsoft and E. Guttman of
Sun Microsystems (May 2005). Its opening example is two people with laptops who meet and want to exchange files
without configuring static addresses or setting up a Dynamic Host Configuration Protocol (DHCP) server
([RFC 3927 §1](https://www.rfc-editor.org/rfc/rfc3927.html#section-1)).

Path MTU Discovery dates from RFC 1191, by J. Mogul of Digital Equipment Corporation and S. Deering of Stanford
University (November 1990). Before it, a host sending off its own network used the lesser of 576 bytes and its
first hop's MTU, which RFC 1191 says wastes Internet resources on the many paths that carry more. For the case
against simply letting routers fragment, the RFC points to Kent and Mogul's 1987 paper *Fragmentation Considered
Harmful* ([RFC 1191 §1](https://www.rfc-editor.org/rfc/rfc1191.html#section-1)).

The weak spot showed within a decade. RFC 2923, by K. Lahey of dotRocket (September 2000), lists routers that fail
to send the Internet Control Message Protocol (ICMP) message and firewalls "misconfigured to suppress all ICMP
messages"; the name "black hole", it notes, had already been in use for many years
([RFC 2923 §2.1](https://www.rfc-editor.org/rfc/rfc2923.html#section-2)).

</details>

```quiz
question: "Why does AWS give every Site-to-Site VPN connection two tunnels, each with its own public address?"
choices:
  - text: "So the connection stays up when AWS takes one tunnel's endpoint down, as long as you configured both"
    correct: true
    why: "The tunnels end in different Availability Zones; with both configured, traffic moves to the other tunnel when one is unavailable."
  - text: "So one tunnel carries traffic toward AWS and the other carries traffic back"
    why: "Both directions can use either tunnel; the split by direction isn't how they are meant to be used."
  - text: "Because IPsec can't carry BGP and data in the same tunnel"
    why: "The BGP session runs inside the tunnel between its inside addresses, next to the data."
```

```quiz
question: "Which AWS gateway can spread traffic toward your data center over several VPN tunnels at once?"
choices:
  - text: "A transit gateway, with ECMP enabled and dynamic (BGP) routing on the connections"
    correct: true
    why: "Transit gateways support ECMP for VPN attachments; AWS requires dynamic routing for it."
  - text: "A virtual private gateway, if you add more VPN connections"
    why: "A virtual private gateway selects one tunnel across all its connections and doesn't support ECMP."
  - text: "Either, as long as both tunnels have the same inside /30"
    why: "Each tunnel has its own /30; two tunnels can't share one."
```

## Part 3 — AWS Direct Connect: one port, many virtual interfaces

**The cable.** A Direct Connect connection is a standard Ethernet fiber between your router and an AWS
router at a Direct Connect location: one end is yours, the other is theirs (AWS, *What is Direct
Connect?*). You either have equipment in that location or reach it through a partner. AWS lists the
requirements your side must meet, and two of them define the rest of this module: **802.1Q VLAN
encapsulation must work across the whole connection**, and **your router must support BGP with Message
Digest 5 (MD5) authentication**, a signature made with a shared key on every segment of the session.

**The virtual interface (VIF).** A bare cable carries nothing useful until you create a **virtual
interface** on it. Each VIF is one VLAN on the cable with one BGP session on it, and it leads to one kind
of destination (AWS, *What is Direct Connect?*; *Direct Connect virtual interfaces*):

| VIF type | Reaches | Through |
|---|---|---|
| private | one VPC's private addresses | that VPC's virtual private gateway, or a Direct Connect gateway to many |
| transit | one or more transit gateways | a Direct Connect gateway |
| public | AWS public services (public endpoints, by their public addresses) | AWS's public network edge |

When you create a VIF you give it a VLAN tag from 1 to 4094, unique on that connection and fixed once
created; an ASN for your side (a private one is from 64512 to 65534 for 16-bit numbers); and an MD5 key, or
let AWS generate one. **MD5 is on by default, and you can't turn it off** (AWS, *Direct Connect virtual
interfaces*). The next reading looks at each of those settings on the wire.

**Why the key lives in TCP, not in BGP.** BGP's first specification, RFC 1105, put BGP on top of a reliable
transport so it wouldn't need its own retransmission and sequencing, and added that "any authentication scheme
used by the transport protocol may be used" ([RFC 1105 §1](https://www.rfc-editor.org/rfc/rfc1105.html#section-1)).
The TCP MD5 signature option is that scheme. Its main purpose is protecting BGP from "spoofed TCP segments",
with "particular concern" for TCP resets ([RFC 2385, Introduction](https://www.rfc-editor.org/rfc/rfc2385.html)).
A forged reset closes the session, and every route learned on it goes with it. AWS's pages don't say why it makes the signature mandatory on
every VIF rather than optional, as Microsoft does.

<details class="deeper"><summary>Going deeper: who wrote the TCP MD5 option</summary>

The author of the TCP MD5 signature option, RFC 2385, is A. Heffernan of Cisco (August 1998).

</details>

```show
title: "One cable, two virtual interfaces"
text: "Simulated: frames for two VIFs cross the same physical connection. The VLAN tag is what keeps them apart."
simplifies: "One connection, no Link Aggregation Group (LAG), and the AWS router is one box for both VIFs. VLAN numbers are this card's examples."
stage:
  nodes:
    cr: {at: [100, 200], kind: router, label: "your router"}
    aws: {at: [450, 200], kind: router, label: "AWS router at location"}
    vgw: {at: [820, 60], kind: gateway, label: "VPC's private gateway"}
    dxgw: {at: [820, 340], kind: gateway, label: "Direct Connect gateway"}
  links: [{cr-aws: "1 fiber"}, aws-vgw, aws-dxgw]
start:
  ports: {cr:aws: {text: "VLAN 101, 102", tone: info}}
tables:
  "VIFs on the connection":
    columns: [VLAN, type, BGP to]
    rows:
      - ["101", private, "VPC's gateway"]
      - ["102", transit, "DX gateway"]
simulate:
  - caption: "A frame tagged VLAN 101 arrives at the AWS router. The tag says it belongs to the private VIF, so its packet goes to that VPC's gateway."
    send: [{path: [cr, aws, vgw], label: "VLAN 101", color: "#e8590c"}]
  - caption: "A frame tagged VLAN 102 on the same cable belongs to the transit VIF and goes toward the Direct Connect gateway and its transit gateways."
    send: [{path: [cr, aws, dxgw], label: "VLAN 102", color: "#e8590c"}]
  - caption: "Each VIF has its own BGP session, between addresses on its own VLAN. A session on VLAN 101 knows nothing about VLAN 102's routes."
    send: [{from: cr, to: aws, label: "BGP on 101", color: "#1c7ed6"}, {from: cr, to: aws, label: "BGP on 102", color: "#1c7ed6", at: 0.4}]
  - caption: "A frame with a tag the AWS side has no VIF for, VLAN 103 here, belongs to nothing and is dropped. A tag typo looks exactly like this."
    send: [{from: cr, to: aws, label: "VLAN 103", color: "#c92a2a", drop: "no VIF on VLAN 103"}]
```

**The Direct Connect gateway.** A private VIF straight to a virtual private gateway reaches one VPC in one
region. A **Direct Connect gateway** lifts that limit: you associate it with virtual private gateways,
transit gateways or a Cloud WAN core network, in any AWS Region except the China Regions, and one VIF to
it reaches all of them (AWS, *Direct Connect gateways*).

AWS describes it as a distributed set of BGP route
reflectors that sits outside the data path, so it is a routing object, not a box your packets cross. It
also doesn't let the gateways associated with it send traffic to each other, apart from one documented
exception for supernets: it joins your network to the VPCs, not the VPCs to each other.

**Predict.** You add a second private VIF for a new VPC, and give it the same VLAN tag as the first, since
it's "a different VPC". What happens?

AWS refuses it: a VLAN tag must be unique on a connection. The tag is the only thing on the cable that says
which VIF a frame belongs to, so two VIFs can't share one.

```quiz
question: "On one Direct Connect connection you have a private VIF on VLAN 101 and a transit VIF on VLAN 102. What decides which one a frame from your router belongs to?"
choices:
  - text: "Its 802.1Q VLAN tag"
    correct: true
    why: "Each VIF is one VLAN on the connection; the AWS router reads the tag to find the VIF."
  - text: "Its destination IP address"
    why: "Routing happens after the frame has been placed in a VIF; on the cable the VLAN tag is what separates them."
  - text: "Which BGP session announced the route, with no tag needed"
    why: "AWS requires 802.1Q across the whole connection; an untagged frame belongs to no VIF."
```

## Part 4 — The same problem in Azure and Google Cloud

**Azure ExpressRoute.** An ExpressRoute **circuit** is a logical connection from your network to Microsoft
through a connectivity provider (Microsoft Learn, *ExpressRoute circuits and peering*). It can carry two
**peerings**, which play the roles of Direct Connect's VIF types:

- **Azure private peering** reaches your virtual networks on their private addresses, like a private or
  transit VIF.
- **Microsoft peering** reaches Microsoft's public services (Microsoft 365, Azure's public services) on
  public addresses you own, like a public VIF.

The difference you'll notice first: **each peering is a pair of BGP sessions**, one on a primary link and
one on a secondary link, and both must be up for Microsoft's availability service level agreement (SLA).
You give Microsoft either a `/29` or two `/30`s per peering; in each `/30`, your router takes the first
address and Microsoft's router the second. Microsoft's side is always AS 12076, and the routers on its side
are called Microsoft Enterprise Edge (MSEE) routers (Microsoft Learn, *ExpressRoute routing
requirements*). Microsoft supports no router redundancy protocol, such as the Virtual Router Redundancy
Protocol (VRRP), on these links; the pair of BGP sessions is the redundancy.

```show
title: "ExpressRoute private peering: one /29, two sessions"
text: "Simulated: a customer hands Microsoft 192.168.100.128/29 for private peering. It splits into two /30s, one per link, and each carries its own BGP session."
simplifies: "The connectivity provider in between is left out, and each MSEE is one box. The /29 is Microsoft's own example."
stage:
  nodes:
    ce1: {at: [100, 80], kind: router, label: "your router 1"}
    ce2: {at: [100, 320], kind: router, label: "your router 2"}
    m1: {at: [550, 80], kind: router, label: "primary MSEE"}
    m2: {at: [550, 320], kind: router, label: "secondary MSEE"}
    vnet: {at: [900, 200], kind: cloud, label: "your virtual networks"}
  links: [{ce1-m1: primary}, {ce2-m2: secondary}, m1-vnet, m2-vnet]
tables:
  "the /29, split":
    columns: [link, "/30", yours, "Microsoft's"]
    rows: []
simulate:
  - caption: "The first /30 goes to the primary link: your router takes its first usable address, Microsoft's the second."
    tables: {"the /29, split": {set: [[primary, "192.168.100.128/30", ".129", ".130"]]}}
  - caption: "The second /30 goes to the secondary link the same way."
    tables: {"the /29, split": {set: [[secondary, "192.168.100.132/30", ".133", ".134"]]}}
  - caption: "Each link carries its own eBGP session with AS 12076."
    send: [{from: ce1, to: m1, label: "OPEN to AS 12076", color: "#1c7ed6"}, {from: ce2, to: m2, label: "OPEN to AS 12076", color: "#1c7ed6", at: 0.3}]
  - caption: "The primary link fails. The secondary session still carries your routes, which is why Microsoft asks for both sessions instead of a router redundancy protocol."
    links: {ce1:m1: down}
    send: [{path: [ce2, m2, vnet], label: "UPDATE", color: "#1c7ed6"}]
```

**Google Cloud Interconnect.** Google offers **Dedicated Interconnect** (your own physical connection to
Google in a colocation facility) and **Partner Interconnect** (through a service provider already connected
to Google). On either, you create **VLAN attachments**: each one allocates an 802.1Q VLAN on the connection
and links your network to one region of one VPC network, through a **Cloud Router** (Google Cloud, *Cloud
Interconnect key terms*). So a VLAN attachment is Google's VIF. The Cloud Router runs the BGP session, but
it doesn't forward packets; Google's own network does that, and the Cloud Router only learns and announces
routes (Google Cloud, *Cloud Router overview*).

Google's VPN, **HA VPN**, has the same "two of everything" design as AWS's: each gateway has two
interfaces with an external address each, and HA VPN routes only with BGP through a Cloud Router (Google
Cloud, *Cloud VPN overview*). Azure's VPN Gateway runs active-passive or active-active (Microsoft Learn,
*About Azure VPN Gateway*).

**Predict.** Of the three providers, whose private circuit gives you one BGP session per VLAN with a
documented local-preference community you can set (a tag on a route; the next reading explains it), and whose gives you a pair of sessions per peering?
Look back at the Parts before the table below answers it.

| What it does | AWS | Azure | Google Cloud |
|---|---|---|---|
| private circuit | Direct Connect connection | ExpressRoute circuit | Dedicated or Partner Interconnect |
| one logical link on it | virtual interface (VIF), one VLAN | peering (private or Microsoft), two sessions | VLAN attachment, one VLAN |
| reach private networks | private or transit VIF | private peering | VLAN attachment to a VPC network's region |
| reach the provider's public services | public VIF | Microsoft peering | (not covered here) |
| BGP speaker on the provider side | the VIF's gateway (virtual private gateway or Direct Connect gateway ASN) | MSEE routers, AS 12076 | Cloud Router |
| one routing object for many networks | Direct Connect gateway | (a circuit links to many virtual networks) | (the VPC network is global) |
| site-to-site VPN | Site-to-Site VPN, two tunnels per connection | VPN Gateway, active-passive or active-active | HA VPN, two interfaces per gateway |

The local-preference communities are AWS's; `cloud-hybrid-reading-circuits` explains them.

```quiz
question: "An ExpressRoute private peering has one of its two BGP sessions down. What is the effect, according to Microsoft's requirements?"
choices:
  - text: "Traffic still flows on the other session, but you are outside the availability SLA until both are up"
    correct: true
    why: "Each peering is a redundant pair of sessions, and Microsoft requires both for its availability SLA."
  - text: "The whole peering is down, because both sessions share one /30"
    why: "Each session has its own /30: the first for the primary link, the second for the secondary."
  - text: "VRRP moves the address to the other router"
    why: "Microsoft supports no router redundancy protocol on these links; the second BGP session is the redundancy."
```

## Part 5 — What this module's labs build, and where the API stops

From the module "Designing a cloud network" on, the cloud labs work through the AWS API: you write OpenTofu with the real AWS
provider, and a mock of AWS in the lab, moto, answers it and stores your objects. A reconciler, `cloudsync`,
reads those objects back and builds the Linux and FRR that make packets follow them. The cloud area's
primer walks one route through all three. This module adds VPNs and circuits to that picture, and here the
mock is thinner than anywhere else.

**VPN: through the API, with one gap filled.** Your OpenTofu creates the customer gateway, the transit
gateway and its route tables, and the VPN connection attached to it, exactly as against AWS. moto stores
them. Upstream moto drops the tunnel options you send and returns a fixed sample configuration (moto source,
`vpn_connections.py`); the lab's moto is patched to keep each tunnel's inside range and key.

The labs' code sets neither, so `cloudsync` chooses each tunnel's inside `/30` and pre-shared key itself, as AWS would, builds the two AWS-side endpoints with
strongSwan and FRR, and publishes a **downloaded configuration** file for you to read, the way you would
download one from AWS. You then configure your own router from it.

**Circuits: the API stops here.** moto implements Direct Connect connections, Link Aggregation Groups and
keys for MACsec (link encryption, covered in the next reading), and none of the virtual interface or Direct Connect gateway calls (moto documentation, *Direct
Connect*). So there is no `aws_dx_private_virtual_interface` for your code to create. In the circuit labs,
the lab builds the provider's side of each circuit: an FRR router with one 802.1Q subinterface per VIF on a
plain virtual cable standing in for the cross-connect. You configure the customer routers in FRR, which is
what a network engineer does on a real circuit, since AWS's side isn't yours to configure anyway.

```mermaid
flowchart TD
  T["your OpenTofu"] -->|"customer gateway,<br/>VPN connection, transit gateway"| M["moto: stores them"]
  M --> S["cloudsync"]
  S -->|"strongSwan + FRR,<br/>downloaded configuration"| V["cloud VPN endpoints"]
  L["the lab itself"] -->|"no API: built at start"| C["provider circuit routers"]
  Y["you, in FRR"] --> R["customer routers"]
```

```show
title: "Where each piece of the hybrid lab comes from"
text: "Simulated: the start of a hybrid lab, piece by piece: what your code creates, what cloudsync and the lab build, and what you configure."
simplifies: "One VPN connection and one circuit; the transit gateway's route tables are one box."
stage:
  nodes:
    ctl: {at: [80, 60], icon: "⌨", label: "ctl: tofu apply"}
    api: {at: [380, 60], kind: cloud, label: "api: moto + cloudsync"}
    vpn: {at: [680, 60], kind: gateway, label: "cloud VPN endpoints"}
    hub: {at: [920, 200], kind: router, label: "transit gateway (FRR)"}
    dx: {at: [680, 340], kind: router, label: "provider circuit router"}
    cr: {at: [300, 340], kind: router, label: "your customer router"}
  links: [ctl-api, api-vpn, vpn-hub, dx-hub, cr-dx, cr-vpn]
tables:
  "who made it":
    columns: [piece, made by]
    rows: []
simulate:
  - caption: "Your tofu apply creates the customer gateway, the transit gateway and the VPN connection. moto stores them and moves no packets."
    send: [{from: ctl, to: api, label: "CreateVpnConnection", color: "#1c7ed6"}]
    tables: {"who made it": {set: [["VPN objects", "your OpenTofu, stored by moto"]]}}
  - caption: "cloudsync reads the VPN connection, picks both tunnels' inside /30s and keys, builds the endpoints and writes the downloaded configuration."
    send: [{from: api, to: vpn, label: "desired state", color: "#2b8a3e"}]
    tables: {"who made it": {set: [["VPN endpoints, tunnel /30s, keys", "cloudsync"]]}}
  - caption: "The provider's circuit router and its VLAN subinterfaces exist from the lab's start: moto has no API for virtual interfaces."
    ports: {dx:cr: {text: "VLAN per VIF", tone: info}}
    tables: {"who made it": {set: [["circuit's provider side", "the lab, at start"]]}}
  - caption: "You configure the customer router in FRR: the tunnels from the downloaded configuration, and a subinterface and BGP session per VIF. Then both links carry routes."
    send: [{from: cr, to: vpn, label: "IKE, BGP", color: "#1c7ed6"}, {from: cr, to: dx, label: "BGP per VIF", color: "#1c7ed6", at: 0.3}]
    tables: {"who made it": {set: [["customer router", "you, in FRR"]]}}
```

**What the labs don't model.** No physical port, colocation, cross-connect order or partner; no bandwidth
tiers, prices or quotas apart from the route limits the next reading names; no link encryption; and real
VPN endpoints are managed services whose internals AWS doesn't publish. Every timer a lab sets that AWS
doesn't document (how often BGP sends keepalives, how fast Bidirectional Forwarding Detection (BFD) runs, how long Dead Peer
Detection waits) is
the lab's own choice, and the workbook says so where it sets it.

**Predict.** A circuit lab's workbook asks you to "create the private VIF". Where do you do it: in
OpenTofu, or somewhere else?

Not in OpenTofu: moto has no VIF API, so the provider's side is already built. "Creating the VIF" in these
labs means configuring your side of it: the subinterface with the VIF's VLAN tag, the address, and the BGP
session with its MD5 key.

```quiz
question: "In this module's VPN labs, where do the tunnels' inside addresses and pre-shared keys come from?"
choices:
  - text: "cloudsync chooses them and publishes them in the downloaded configuration, because the labs' OpenTofu sets no tunnel options"
    correct: true
    why: "Left out of the code, AWS chooses them; in the lab the reconciler does, and it would use values you set in tunnel1_inside_cidr and tunnel1_preshared_key."
  - text: "moto generates them, as AWS would"
    why: "moto stores the connection; cloudsync is what turns it into working tunnels, addresses and keys included."
  - text: "You pick them in the customer router and AWS learns them by BGP"
    why: "BGP runs inside the tunnel and can't set it up; both ends must agree on the addresses and key first."
```

## Summary

- A hybrid network joins your data center to a VPC over a VPN, which is encrypted and quick to set up but rides on
  the Internet's paths, or over a private circuit, which takes longer to order but has a fixed path and capacity.
- A private circuit is private because no one else's traffic is on its path, not because it is encrypted: by default
  it is not.
- Both kinds of link carry BGP, and a typical design uses a circuit for steady traffic and keeps a VPN as its backup.
- Every AWS Site-to-Site VPN connection has two tunnels in different Availability Zones, so you must configure both
  for the connection to survive maintenance on one.
- For traffic toward your data center, a virtual private gateway uses one tunnel across all its connections, while a
  transit gateway can spread traffic over several with ECMP when the connections use BGP.
- On Direct Connect, each virtual interface is one VLAN with one BGP session, MD5 is always on, and the interface's
  type (private, transit or public) decides what it reaches.
- Azure ExpressRoute runs a pair of BGP sessions per peering, and Google Cloud uses one VLAN attachment to a Cloud
  Router, which handles the routes and forwards no packets.
- In this module's labs, OpenTofu creates the VPN through the mock API, the lab builds the provider's side of each
  circuit, and you configure the customer routers in FRR.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Hybrid network | your data center and a cloud network joined privately, as if the cloud were one more site | The big picture |
| Private circuit | a physical Ethernet connection between your router and the provider's | Concepts for this lesson |
| Colocation facility | a building where many networks rent space and run cables to each other | Concepts for this lesson |
| Private ASN | an AS number set aside so that networks can run BGP without registering one | Concepts for this lesson |
| Customer gateway | the object that stands for your router in AWS: its public address and its ASN | Part 2 |
| Virtual private gateway | an AWS-side gateway attached to one VPC; it uses one VPN tunnel toward you | Part 2 |
| Inside addresses | the two ends of a tunnel's own link, from a /30, between which BGP runs | Part 2 |
| Virtual interface (VIF) | one VLAN on a Direct Connect connection with one BGP session on it | Part 3 |
| Direct Connect gateway | a routing object that joins one VIF to gateways in many Regions, outside the data path | Part 3 |
| ExpressRoute peering | a pair of BGP sessions on a circuit, to your virtual networks or to Microsoft's public services | Part 4 |
| VLAN attachment | Google Cloud's VIF: one 802.1Q VLAN linking your network to one region of a VPC network | Part 4 |
| Cloud Router | Google Cloud's BGP speaker: it learns and announces routes but forwards no packets | Part 4 |

## Check your understanding

1. Your company's data center must reach a VPC with a path whose latency doesn't change during the day.
   Which link fits, and what would you keep as its backup?

   <details class="deeper"><summary>Answer</summary>

   A private circuit, because its path doesn't cross the Internet. A site-to-site VPN makes a good backup:
   it uses a different path and can be created through the API in minutes.

   </details>

2. You need four tunnels' worth of capacity from AWS toward your data center. What do you attach the VPN
   connections to, and how do they route?

   <details class="deeper"><summary>Answer</summary>

   A transit gateway with VPN ECMP enabled, and dynamic (BGP) routing on every connection. A virtual
   private gateway uses one tunnel for that direction.

   </details>

3. A private VIF and a transit VIF share one Direct Connect connection. Name the field that separates them
   on the cable and the setting AWS always turns on for their BGP sessions.

   <details class="deeper"><summary>Answer</summary>

   The 802.1Q VLAN tag separates them, and MD5 authentication is always on for the BGP session.

   </details>

4. What does a Google Cloud VLAN attachment have in common with a Direct Connect VIF, and what does an
   ExpressRoute peering have that neither has?

   <details class="deeper"><summary>Answer</summary>

   Both are one 802.1Q VLAN on a physical connection with a BGP session. An ExpressRoute peering is
   always a pair of BGP sessions, on a primary and a secondary link.

   </details>

5. In the circuit labs, which side of the circuit do you configure, and why isn't it done in OpenTofu?

   <details class="deeper"><summary>Answer</summary>

   The customer side, in FRR. moto has no API for virtual interfaces or Direct Connect gateways, so the
   lab builds the provider's side itself.

   </details>

## Where you'll see this

- `cloud-hybrid-reading-circuits`: a VIF on the wire, the BGP settings providers fix, local-preference
  communities, and which route wins when a prefix arrives over a circuit and a VPN.
- `platform-cloud-connect-hybrid-vpn`: a single VPN tunnel into a hub, built by hand, the starting point for
  this module's two-tunnel labs.
- `wan-ipsec`: the IKE and IPsec mechanics under every tunnel here.
- `inet-multihoming-te`: the same steering tools (longer prefixes, prepending, local preference) used later
  between two circuits.
- `switching-vlans`: the 802.1Q tag every virtual interface rides on.

## Reference

- [AWS, *How AWS Site-to-Site VPN works*](https://docs.aws.amazon.com/vpn/latest/s2svpn/how_it_works.html): customer gateway, virtual private gateway (default ASN 64512), transit gateway, two tunnels, customer device starts IKE by default
- [AWS, *Tunnel options for your Site-to-Site VPN connection*](https://docs.aws.amazon.com/vpn/latest/s2svpn/VPNTunnels.html): two tunnels with their own public addresses in different Availability Zones; traffic toward AWS uses both, traffic from AWS prefers one
- [AWS, *Get started with Site-to-Site VPN*](https://docs.aws.amazon.com/vpn/latest/s2svpn/SetUpVPNConnections.html): inside `/30` from `169.254.0.0/16`, pre-shared keys, the downloadable example configuration
- [AWS, *Route tables and Site-to-Site VPN route priority*](https://docs.aws.amazon.com/vpn/latest/s2svpn/vpn-route-priority.html): one tunnel selected on a virtual private gateway, no ECMP there, ECMP on a transit gateway
- [AWS, *Site-to-Site VPN quotas*](https://docs.aws.amazon.com/vpn/latest/s2svpn/vpn-limits.html): 1.25 Gbps per standard tunnel, ECMP needs dynamic routing, MTU 1446 and MSS 1406, no Path MTU Discovery
- [AWS, *What is Direct Connect?*](https://docs.aws.amazon.com/directconnect/latest/UserGuide/Welcome.html): the cable, network requirements (802.1Q, BGP with MD5), the three VIF types
- [AWS, *Direct Connect virtual interfaces*](https://docs.aws.amazon.com/directconnect/latest/UserGuide/WorkingWithVirtualInterfaces.html): VLAN 1–4094, unique and fixed; MD5 on by default; private ASN ranges
- [AWS, *Direct Connect gateways*](https://docs.aws.amazon.com/directconnect/latest/UserGuide/direct-connect-gateways-intro.html): associations, global scope, route reflectors outside the data path
- [AWS, *Direct Connect quotas*](https://docs.aws.amazon.com/directconnect/latest/UserGuide/limits.html): port speeds
- [Microsoft Learn, *ExpressRoute circuits and peering*](https://learn.microsoft.com/en-us/azure/expressroute/expressroute-circuit-peerings): private and Microsoft peering, a pair of BGP sessions per peering
- [Microsoft Learn, *ExpressRoute routing requirements*](https://learn.microsoft.com/en-us/azure/expressroute/expressroute-routing): `/29` or two `/30`s, address assignment, AS 12076, no router redundancy protocols; MD5 optional (Part 3)
- [Microsoft Learn, *About Azure VPN Gateway*](https://learn.microsoft.com/en-us/azure/vpn-gateway/vpn-gateway-about-vpngateways): active-passive or active-active
- [Google Cloud, *Cloud Interconnect key terms*](https://docs.cloud.google.com/network-connectivity/docs/interconnect/concepts/terminology): Dedicated and Partner Interconnect, VLAN attachments
- [Google Cloud, *Cloud Router overview*](https://docs.cloud.google.com/network-connectivity/docs/router/concepts/overview): BGP only, no packet forwarding
- [Google Cloud, *Cloud VPN overview*](https://docs.cloud.google.com/network-connectivity/docs/vpn/concepts/overview): HA VPN's two interfaces, dynamic routing only
- [moto documentation, *Direct Connect*](https://docs.getmoto.org/en/latest/docs/services/directconnect.html): connections, LAGs and MACsec keys implemented; no virtual interface or Direct Connect gateway calls
- [AWS, *Introducing Amazon Virtual Private Cloud*](https://aws.amazon.com/about-aws/whats-new/2009/08/26/introducing-amazon-virtual-private-cloud) (August 26, 2009): limited beta, a bridge to existing infrastructure over a VPN connection (Introduction)
- [AWS, *Announcing AWS Direct Connect*](https://aws.amazon.com/about-aws/whats-new/2011/08/03/Announcing-AWS-Direct-Connect) (August 3, 2011): bypassing the public Internet; first location Equinix, Ashburn, Virginia (Introduction)
- [Microsoft News Center, *Microsoft helps enterprises embrace mobile-first, cloud-first world*](https://news.microsoft.com/source/2014/05/12/microsoft-helps-enterprises-embrace-mobile-first-cloud-first-world/) (May 12, 2014): ExpressRoute available, with its first providers (Introduction)
- [RFC 6996 §1, §4, §5](https://www.rfc-editor.org/rfc/rfc6996.html): private-use ASNs, today's two ranges (Concepts)
- [RFC 3927 §1, §2.7](https://www.rfc-editor.org/rfc/rfc3927.html#section-2.7) (S. Cheshire, B. Aboba, E. Guttman, May 2005): what link-local addresses were designed for; 169.254/16 link-local addresses are never forwarded (Part 2)
- [RFC 1191](https://www.rfc-editor.org/rfc/rfc1191.html) (J. Mogul, S. Deering, November 1990), §1: Path MTU Discovery, the 576-byte practice before it, the pointer to Kent and Mogul's *Fragmentation Considered Harmful* (SIGCOMM '87 workshop, August 1987); [RFC 2923 §2.1](https://www.rfc-editor.org/rfc/rfc2923.html#section-2.1) (K. Lahey, September 2000): its black hole when the routers' messages are lost, its causes and symptoms (Part 2)
- [Computer History Museum, *The Two-Napkin Protocol*](https://computerhistory.org/blog/the-two-napkin-protocol/) (Paula Jabloner, March 4, 2015): Lougheed and Rekhter design BGP in 1989 (Introduction)
- [RFC 1105 §1](https://www.rfc-editor.org/rfc/rfc1105.html#section-1): BGP over a reliable transport, and the transport's authentication (Introduction, Part 3)
- [RFC 2385](https://www.rfc-editor.org/rfc/rfc2385.html), Introduction: the TCP MD5 option's purpose, spoofed segments and resets (Part 3)
- [moto source, `vpn_connections.py`](https://github.com/getmoto/moto/blob/master/moto/ec2/models/vpn_connections.py): upstream moto stores no tunnel options and returns a fixed sample configuration; the lab's moto is patched to keep them
