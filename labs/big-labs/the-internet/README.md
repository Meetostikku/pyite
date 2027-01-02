# The Internet, from CDN to you

## Introduction

**What it is, and the problem it solves.** When you open a web page, the request crosses networks run
by companies that have never heard of you: your Internet service provider (ISP), the providers your
ISP pays, the exchanges where networks meet, and the content delivery network (CDN) that holds a copy
of the page near you. No one is in charge of the whole path. Each network decides, by its own rules
and its own contracts, where to send your packets next, and tells the others what it can reach using
one protocol: the Border Gateway Protocol (BGP).

**Where it came from: BGP.** The design began over lunch. At an Internet Engineering Task Force (IETF)
meeting in 1989, Kirk Lougheed of Cisco and Yakov Rekhter of International Business Machines (IBM)
sketched it on napkins, and it became Request for Comments (RFC) 1105 that June
([Computer History Museum](https://computerhistory.org/blog/the-two-napkin-protocol/)). They ran it
over the Transmission Control Protocol (TCP). The RFC says a message protocol might have suited BGP
better, but TCP was already in virtually all commercial routers and hosts
([RFC 1105](https://www.rfc-editor.org/rfc/rfc1105.html)).

**Where it came from: anycast and the CDN.** Both are from the 1990s. Craig Partridge, Trevor Mendez
and Walter Milliken of Bolt Beranek and Newman (BBN) described anycast in 1993
([RFC 1546](https://www.rfc-editor.org/rfc/rfc1546.html)). The CDN came from a challenge: in early
1995 Tim Berners-Lee asked his colleagues at the Massachusetts Institute of Technology (MIT) for a
better way to handle congestion on the web. The mathematician Tom Leighton took it up, and with Danny
Lewin he founded Akamai in 1998 ([Akamai](https://www.akamai.com/company/company-history)).

**The other pieces.** Steve Deering described the group model of Internet Protocol (IP) multicast at
Stanford University in RFC 1112, in August 1989
([RFC 1112](https://www.rfc-editor.org/rfc/rfc1112.html)). Engineers from three companies published
the Point-to-Point Protocol over Ethernet (PPPoE) in February 1999
([RFC 2516 §1](https://www.rfc-editor.org/rfc/rfc2516.html#section-1)). The design of layer 3 virtual
private networks (VPNs) is from Cisco: Eric Rosen and Yakov Rekhter, one of BGP's two authors,
published it in March 1999 ([RFC 2547](https://www.rfc-editor.org/rfc/rfc2547.html)). The Internet
Assigned Numbers Authority finished allocating IPv4 address blocks on February 3, 2011
([RFC 6269 §1](https://www.rfc-editor.org/rfc/rfc6269.html#section-1)).

**Where it's used today.** BGP is still the one protocol between networks. The Classless Inter-Domain
Routing (CIDR) Report, which follows the Internet's BGP routing table, counted 80,276 autonomous
systems (ASes) in the routing system in its report for January 1, 2027, and about 1.1 million IPv4
prefixes at the end of December 2026 ([CIDR Report](https://www.cidr-report.org/as2.0/)).

**Where this lab fits.** This is the first of three big labs in the module "Big labs: the life of a
packet". Each one stands on its own and can be done in any order: this one, then `big-ai-data-center`
(the network inside one graphics processing unit (GPU) cluster) and `big-three-data-centers` (one
company's sites across the Internet). Here you follow a web page from a CDN, across transit providers
and exchanges, to a home.

## Before you start

This lab puts many protocols together and teaches none of them from the start. Each one has its own
module. If one is new to you, work through its module first:

- `bgp`: sessions, best-path selection, route reflectors, communities and policy.
- `inet-rpki-rov` and `inet-ixp-route-servers` in `internet-edge`: route origin validation and peering
  at an exchange.
- `ospf` and the Intermediate System to Intermediate System (IS-IS) module: the interior routing
  protocols inside each network.
- `mpls`, `sr-mpls` and `srv6`: the three ways a tier-1 carries traffic across its core.
- `multicast`: group membership, sparse-mode trees, source-specific multicast and anycast rendezvous
  points.
- `services-nat`, `basics-dhcp` and `basics-dns`: address sharing, addresses and names for home users.

## Scenario

This lab is a small copy of that Internet, deployed on your laptop: 14 networks (autonomous systems,
or ASes), 70 routers and 27 servers, every one running real software. Each network is built the way
real ones of its kind are, smaller than life but not simpler:

- **Three tier-1 providers** (T1-A, T1-B, T1-C) sell **transit**, which is carrying a customer's traffic
  to and from the whole Internet, and pay no one. Each one carries traffic across its core in a
  different way:
  - T1-A with Multiprotocol Label Switching (MPLS) and the Label Distribution Protocol (LDP);
  - T1-B with segment routing over MPLS (SR-MPLS);
  - T1-C with IPv6 and segment routing over IPv6 (SRv6).

  Two of them also sell private networks to businesses: layer 3 virtual private networks (VPNs).
- **Three regional providers** buy transit from two tier-1s each and sell it to access ISPs.
- **Three access ISPs** are the networks people connect to at home. Each one gives every subscriber
  an address by Dynamic Host Configuration Protocol (DHCP), gives every home a real IPv6 address, and
  runs a Domain Name System (DNS) resolver. ISPs 1 and 2 make subscribers share public IPv4 addresses:
  carrier-grade network address translation (NAT), or CGNAT. ISP 3 gives standard service: each home
  gets a public IPv4 address of its own, with no NAT.
- **Two Internet exchange points (IXPs)**. An IXP is a shared switch where networks connect once and
  exchange traffic for free. Its route servers mean each member needs only two BGP sessions.
- **A CDN** with six points of presence (PoPs). All six announce one anycast address for the shop's
  website, and each has an nginx cache behind it. The **origin**, the shop's own web server, sits
  behind T1-B.
- **DNS**: two authoritative servers for `shop.example`, and a resolver in each access ISP.
- **Resource Public Key Infrastructure (RPKI)**: a validator that tells routers which AS may announce
  which prefix.
- **Multicast**. ISP 2 runs Internet Protocol television (IPTV): three channels from a headend to its
  homes, with source-specific multicast (SSM). Regional 1 has a studio whose channel any network may
  carry. Two rendezvous points share one address for it (anycast RP). ISP 1 buys that channel across
  the AS boundary, using the Multicast Source Discovery Protocol (MSDP) and multicast BGP (MBGP).

You have the view no real operator ever has: every router of every network, at once. There's no
step-by-step. First you **watch** a page load, then you **investigate** why each network does what it
does. For now the lab is informational: it starts healthy. Hands-on challenges, each in the shoes of
one network's operators, come in a later release.

> Start it with `labctl start big-the-internet`. It needs two to three minutes after the deploy to
> converge. The interior gateway protocols (IGPs) come up first, then BGP inside each network (iBGP),
> then BGP between networks (eBGP) and RPKI. The users' DHCP and DNS come last.
> `labctl check big-the-internet --wait 180` waits for the baseline checks.

### What this lab can and can't show

A real tier-1 has far more routers and carries the full Internet routing table. Here each tier-1 has
eight routers, and the whole Internet has 29 prefixes.

- **Addresses and AS numbers.** The addresses that stand for public ones come from ranges set aside for
  documentation and testing, in the Request for Comments (RFC) series: RFC 5737, RFC 2544 and RFC 3849.
  The rest keep their real-world roles: shared space behind the CGNATs, private addresses at the VPN
  sites, unique local addresses for SRv6, and real multicast ranges. The networks' AS numbers come from
  the documentation range (RFC 5398), the VPN sites' from the private range (RFC 6996).
- **DNS.** The lab has no DNS root servers: the resolvers already know where `shop.example`'s servers are.
- **RPKI.** The validator is given its list of route origin authorizations (ROAs). A real one
  downloads and checks the signed objects published in the RPKI's repositories (RFC 6480).
- **Certificates.** The caches' Transport Layer Security (TLS) certificates are signed by no one, so
  the users' `curl` runs with `-k`.

Everything else runs as it would in production: BGP with real policies, MPLS labels in the kernel,
SRv6 encapsulation, NAT in nftables, DHCP, router advertisements and DNS.

Multicast here is real Protocol Independent Multicast (PIM), in the Linux kernel's multicast
routing, but small:

- Each channel is 16 kbit/s.
- It is IPv4 only. IPv6 multicast, with Multicast Listener Discovery (MLD) and pim6d, is left out.
- The subscribers' local area networks (LANs) flood multicast to every port. They don't snoop on the
  Internet Group Management Protocol (IGMP) to send it only where it was asked for.

The multicast between networks has a limit of its own. The lab shows how any-source multicast, where a
receiver asks for a group without naming a sender, works between ASes with MSDP. It doesn't show how
widely that is deployed. In 2020 the IETF recommended against it:
between networks, use source-specific multicast instead
([RFC 8815 §4.1](https://www.rfc-editor.org/rfc/rfc8815.html#section-4.1)).

It is here because you may still meet it, and because seeing its moving parts explains the advice.
ISP 2's IPTV, by contrast, stays inside one access network and uses SSM.

## Concepts for this lab

**One protocol between networks.** Inside one network, routers can share a full map and agree on the
shortest path. Between companies that fails twice: no one wants to publish their map, and "shortest"
isn't what they care about. BGP lets a network say only which prefixes it can reach and which ASes
lie on the way. That list is enough to spot a loop and to apply a policy, and it gives away little
else.

BGP has no built-in way to check that a network's claims are true: that gap is what RPKI, below, fills.

**Customers, peers and providers.** Every BGP session between two networks is a business relationship.
A **customer** pays its **provider** to carry its traffic to and from the whole Internet. Two **peers**
exchange traffic between their own customers for free, because both benefit. The rules that follow
are simple. They are sometimes called the **Gao-Rexford model**, after the researchers who wrote them
down (RFC 9234 notes the name).

- **Which route to prefer:** routes from customers first (they pay you), then peers (free), then
  providers (you pay them).
- **Whom to tell:** send everything to your customers. Send peers and providers only your own routes
  and your customers'. Otherwise you'd carry traffic between two networks that pay you nothing, at
  your own cost.

The money explains why networks follow these rules. There is also a reason for the rest of us to be glad
they do. If every network picks its policies freely, the policies can conflict, and routes can then flip
back and forth without ever settling. Checking everyone's policies centrally isn't practical.

But if each network simply prefers its customers' routes and passes routes on only by rules like those
above, routing always settles, with nobody in charge. The proof has one condition, a sane hierarchy: no
network may be, through a chain of others, its own provider
([Gao and Rexford, 2001](https://www.cs.princeton.edu/~jrex/papers/ton01-stable.pdf)).

Here every network tags each route as it arrives with a community: a label BGP carries along with the
route (`x:100` customer, `x:200` peer, `x:300` provider). It sets a local preference from the tag
(200, 150, 100), and it filters what it sends out on those tags. A network that sends a provider's
routes to another provider **leaks** them. The second provider may then start sending traffic
through it.

Why tag routes at all? Without communities a router can sort routes only by prefix or by AS path, so
every new customer means longer filters. A community lets the router at the edge put a route in a group
once, and every other router acts on the group
([RFC 1997](https://www.rfc-editor.org/rfc/rfc1997.html)). The weakness is that a tag is only a
convention: a router that forgets to set it or to check it leaks. (That last point is the lesson's own
reasoning.)

<details class="deeper"><summary>Going deeper: where the policy rules and communities came from</summary>

**Policy and communities.** Lixin Gao and Jennifer Rexford published their proof in 2001
([Gao and Rexford, 2001](https://www.cs.princeton.edu/~jrex/papers/ton01-stable.pdf)). Communities date
from 1996 ([RFC 1997](https://www.rfc-editor.org/rfc/rfc1997.html)).

</details>

Leaks spread because of the preference rule itself. The second provider sees the leaked route arrive
from a customer, and customer routes win. Leaks are often accidents, and the leaking network may not be
able to carry the traffic it attracts ([RFC 7908 §3.1](https://www.rfc-editor.org/rfc/rfc7908.html#section-3.1)).

**Internet exchanges and route servers.** An IXP is, physically, a switch in a building. Each member
connects one port and gets one address on the shared peering LAN. Any two members could open a BGP
session, but with hundreds of members that's tens of thousands of sessions.

A **route server** collects every member's routes and passes them on unchanged. The next hop stays the
member that announced them, because a route server must pass the NEXT_HOP unmodified. So traffic goes
straight from member to member across the switch, and the route server never sees it (RFC 7947 §2.2.1).

The route server saves work, and it costs control. It normally picks one best route per prefix for
everybody. If its choice may not be passed on to you, because that member has asked for that, you may
get no route at all, even though a second one exists. This is called **path hiding**, and avoiding it
means computing a separate choice for each member
([RFC 7947 §2.3](https://www.rfc-editor.org/rfc/rfc7947.html#section-2.3)). Members also trust a third
party with their routing, in the lesson's own reasoning.

**Anycast.** Six PoPs announce the same prefix, 192.0.2.0/24, and each has 192.0.2.80 on its cache.
From wherever you are, BGP picks a best path to the prefix, and that path ends at the nearest PoP.
"Nearest" here is in BGP's sense: the fewest networks and the cheapest relationship. So the same
address leads to different servers for different users.

The idea suits users who want a service and don't care which server gives it
([RFC 1546](https://www.rfc-editor.org/rfc/rfc1546.html)). Not every CDN steers users with anycast. This
one does because it shows BGP at work.

Anycast has a price. The routing system, not the client, picks the server. If routes change during a long
download, the packets may reach a cache that doesn't know the connection. (That example is the lesson's
own reading of the RFC.) So the choice of node should stay stable for much longer than a transaction lasts
([RFC 4786 §4.1](https://www.rfc-editor.org/rfc/rfc4786.html#section-4.1)). The same RFC calls load
balancing between anycast nodes typically difficult
([RFC 4786 §3.1](https://www.rfc-editor.org/rfc/rfc4786.html#section-3.1)).

<details class="deeper"><summary>Going deeper: what "nearest" means to BGP</summary>

Each router ranks its routes to `192.0.2.0/24` in a fixed order (RFC 4271 §9.1.1 and §9.1.2.2). It
keeps only the routes that tie at each step and moves on:

1. **Highest degree of preference**, for routes from other ASes the local preference (LOCAL_PREF) that
   policy set: here 200 for a customer, 150 for a peer, 100 for a provider. The business relationship
   wins before distance is even looked at.
2. **Shortest AS_PATH**: fewest networks to cross.
3. **Lowest `ORIGIN`** value.
4. **Lowest MULTI_EXIT_DISC**, compared only between routes from the same neighboring AS.
5. **eBGP over iBGP**: a route learned directly from another network beats one relayed inside your
   own.
6. **Lowest interior cost to the NEXT_HOP**: the exit closest inside your own network.
7. **Lowest BGP identifier**, then lowest peer address, so the choice is always unique.

Implementations add steps of their own. The FRRouting (FRR) documentation ("Route Selection") starts
with a local `weight` before LOCAL_PREF. Nothing in the list measures kilometers or delay. Anycast
sends you to the PoP your networks' policies and AS paths favor, which need not be the physically
closest one.

</details>

**RPKI and route origin validation (ROV).** BGP believes what it's told. Suppose a network announces
someone else's prefix (a hijack), or a more-specific piece of it. Traffic goes there. A more-specific
always wins, because routers choose the longest matching prefix.

It has happened to one of the largest sites there is. On February 24, 2008, Pakistan Telecom set out to
block YouTube at home and announced 208.65.153.0/24, a piece of YouTube's /22. Its provider passed the
route on, and YouTube's traffic from around the world went to Pakistan. YouTube answered with two /25s,
more specific still. The bogus route was withdrawn after a little more than two hours
([case study by Réseaux IP Européens (RIPE)](https://www.ripe.net/about-us/news/youtube-hijacking-a-ripe-ncc-ris-case-study/)).

RPKI lets an address holder sign a statement, the ROA: "AS64505 may announce 192.0.2.0/24, no longer
than /24". A validator checks these statements and serves the list to routers over the RPKI-to-Router
protocol (RTR).

RFC 8210 §9 names Transmission Control Protocol (TCP) port 323 (`rpki-rtr`) for RTR over plain TCP.
This lab's validator listens on TCP port 3323. A router doing ROV marks each route valid, invalid or
not found (RFC 6811), and here it drops the invalid ones. ROV protects only the paths through networks
that do it.

Why a separate validator? RTR was kept simple on purpose, so that much of the router hardware of its
day could run it. A server does the cryptography, and the router receives a plain list
([RFC 8210 §1](https://www.rfc-editor.org/rfc/rfc8210.html#section-1)). The cost, in the lesson's own
reasoning, is one more system to run and to trust.

ROV also checks only one thing: whether the AS at the *end* of the path may announce the prefix. An
attacker who puts the right AS number at the end of a made-up path still passes. RFC 6811 says
itself that it only partially meets the need
([RFC 6811 §1](https://www.rfc-editor.org/rfc/rfc6811.html#section-1)).

**CGNAT.** There aren't enough IPv4 addresses for every home. So access ISPs give subscribers
addresses from 100.64.0.0/10, the shared address space of RFC 6598. The broadband network gateway
(BNG), the subscribers' first router, translates them to a small pool of public addresses. Many
subscribers share each public address, told apart by port.

The central pool of IPv4 addresses ran out in 2011
([RFC 6269 §1](https://www.rfc-editor.org/rfc/rfc6269.html#section-1)). Why a new range, when 10.0.0.0/8
exists? Because the ISP doesn't control what's inside the home. If a home router uses 10.0.0.0/8 on its
inside, and the ISP hands it an address from the same block on its outside, some routers may not cope
([RFC 6598 §3](https://www.rfc-editor.org/rfc/rfc6598.html#section-3)). A block that no home should use
avoids the clash.

Sharing has a cost, and everyone pays some of it:

- A public address no longer points to one customer, so to trace abuse the ISP may need to log the
  address, the port and the time of every mapping
  ([RFC 6888 §4](https://www.rfc-editor.org/rfc/rfc6888.html#section-4)).
- A site that blocks one bad visitor by address blocks the neighbors too
  ([RFC 6269 §13.1](https://www.rfc-editor.org/rfc/rfc6269.html#section-13.1)).
- Incoming connections to a home need extra help to work
  ([RFC 6269 §5.2](https://www.rfc-editor.org/rfc/rfc6269.html#section-5.2)).

IPv6 needs none of this: each home gets a /64 of its own. And not every ISP needs CGNAT. ISP 3 here
still has enough IPv4 to give each home a public address. Its packets keep their source address all
the way, as every packet did before CGNAT.

**From the home to the BNG: the access network.** In this lab a home plugs straight into its BNG's LAN.
A real line crosses one more box first, and which box depends on the wire into the house:

- **Telephone wire (DSL).** A digital subscriber line access multiplexer (**DSLAM**), in the local exchange
  or a street cabinet, ends many DSL lines and hands their traffic to the ISP over a shared uplink,
  for example with each home in its own virtual LAN (VLAN).
- **Cable television coax.** A cable modem termination system (**CMTS**) speaks Data Over Cable Service
  Interface Specification (**DOCSIS**) with the cable modems in a neighborhood, which all share the
  same coax.
- **Fiber to the home (FTTH).** An optical line terminal (**OLT**) talks to an optical network terminal
  (**ONT**) in each home over a passive optical network (**PON**). One fiber is split, with no power in
  between, to a group of homes. How many depends on the PON standard and the operator's design.

All three only carry frames. The BNG is still where the subscriber's session ends. It does three jobs:

- It hands out the address: by DHCP, as here, or by Point-to-Point Protocol over Ethernet
  (**PPPoE**), where the home router logs in first.
- It checks the subscriber with the ISP's Remote Authentication Dial-In User Service (RADIUS) server.
- It applies the subscriber's speed and policy.

PPPoE is a good example of a design that follows a business. Dial-up gave ISPs a login and a bill
per user. Plain Ethernet, the cheapest way to connect a home's computers, offers neither. PPPoE runs the
dial-up protocol over Ethernet, so the ISP keeps its control and the user keeps a familiar login
([RFC 2516 §1](https://www.rfc-editor.org/rfc/rfc2516.html#section-1)). In the lesson's own reasoning,
DHCP needs no login and adds no extra header, but the ISP has to recognize the line in some other way.

So from the BNG inwards, every kind of line looks the same. That is why this lab can leave the access
box out.

**Three ways across a core.** A tier-1's provider edge routers (PEs) know the whole Internet from
BGP. The core routers (P routers) should only have to know how to reach the PEs. The three tier-1s
solve this in three ways.

The idea they share is to look at a packet's destination once. The first router decides where the
packet leaves the core and writes that decision on the packet. The routers after it read only the
short note, not the destination itself
([RFC 3031 §2.1](https://www.rfc-editor.org/rfc/rfc3031.html#section-2.1)). So a P router can ignore
every Internet route and every customer's route.

| Core | How a packet finds the exit PE |
|---|---|
| **LDP** (T1-A) | Every router picks its own label for each loopback and tells its neighbors through LDP. The labels are local, so the label can change at every hop. |
| **SR-MPLS** (T1-B) | Each router has one number, its index, sent in IS-IS. Every router computes the same label from it: the start of the segment routing global block plus the index. Here that is 16000 + index, from `segment-routing global-block 16000 23999`. No extra protocol is needed. |
| **SRv6** (T1-C) | IPv6 addresses instead of labels. Each PE owns a block of addresses, its locator. An address in it can mean "decapsulate this and look it up in virtual routing and forwarding table (VRF) X". |

Why three answers to one question? The lesson's own reading: each one drops something the one before it
needed.

- **LDP** follows the IGP, so little has to be planned by hand.
  - The price: it's a second protocol in every core router, with its own sessions, and it can lag behind
    the IGP. A link whose labels aren't there yet is a black hole for VPN traffic
    ([RFC 5443 §1](https://www.rfc-editor.org/rfc/rfc5443.html#section-1)).
- **SR-MPLS** removes that second protocol: the IGP carries the labels. It also lets the first router
  write a whole route on the packet, as a list of labels, while the core remembers nothing per flow
  ([RFC 8402 §1](https://www.rfc-editor.org/rfc/rfc8402.html#section-1)).
  - The price is planning: each router needs its own index, and the RFC recommends the same label block on
    every router ([RFC 8402 §3.1.2](https://www.rfc-editor.org/rfc/rfc8402.html#section-3.1.2)).
- **SRv6** removes MPLS too. A router in the middle just forwards IPv6 by destination address
  ([RFC 8754 §4.2](https://www.rfc-editor.org/rfc/rfc8754.html#section-4.2)).
  - The price is size: an outer IPv6 header is 40 bytes, a label is 4.

**Layer 3 VPNs.** A provider can carry a business's private routes between its sites. On each PE they
sit in a VRF, a separate routing table, apart from the Internet and from other customers. BGP carries
the routes between PEs with a route target that says which VPN they belong to.

With MPLS, the far PE also hands out a VPN label. The packet crosses the core with two labels: the
outer one to reach the PE, the inner one to find the VRF. With SRv6, one IPv6 address does both
jobs.

The design had two problems to solve:

- **Overlapping addresses.** Routes of different VPNs must stay distinct even if their address spaces
  overlap. The route distinguisher in each BGP route does that
  ([RFC 4364 §1.3](https://www.rfc-editor.org/rfc/rfc4364.html#section-1.3)).
- **A core that can grow.** Customers' routes must stay out of the core. The two levels of labels do that
  ([RFC 4364 §15](https://www.rfc-editor.org/rfc/rfc4364.html#section-15)).

It separates customers but encrypts nothing, so a customer who needs secrecy must add it
([RFC 4364 §1.6](https://www.rfc-editor.org/rfc/rfc4364.html#section-1.6)).

**Multicast and IGMP.** A multicast group is an address (224.0.0.0/4) that stands for "everyone who
asked". A sender sends one packet to the group. Routers copy it only where a link leads to someone who
wants it, so a link carries one copy however many watch behind it.

Hosts join and leave a group when they like, and a sender needn't be a member or know who is listening
([RFC 1112](https://www.rfc-editor.org/rfc/rfc1112.html)). Compare the alternative. A television channel
sent separately to 10,000 homes crosses the ISP's core 10,000 times. The price of sending it once, in the
lesson's own reasoning, is that every router on the way must remember each group it is carrying.

A receiver asks with IGMP. It sends a membership report to its LAN, and its router (the IGMP querier)
asks again now and then to see who is still there. IGMPv2 names only the group. IGMPv3 can also name
the sources, which is what SSM needs.

Between routers, PIM builds a tree for each group, from the receivers back towards the source. Each
router sends its **join** out of the interface that its own route to the source uses. Data that
arrives on any other interface is dropped. This is the **reverse path forwarding (RPF) check**.

Why so strict? Picture a loop. A looping unicast packet is one packet, and it dies when its hop count
runs out. A looping multicast packet can be copied at every router on every lap. Accepting data from one
direction only stops that. The cost is that multicast depends on the *return* path: if the route to the
source points elsewhere, good data is thrown away. (Both points are the lesson's own reasoning.)

**SSM and ASM.** In **source-specific multicast** (232.0.0.0/8) the receiver asks for a source and a
group, an (S,G) channel. Joins go straight towards the source. No other router needs to know who
sends. That suits IPTV, where the operator knows its own sources.

SSM is the younger model and does less on purpose. Because the receiver names the source, the
network doesn't have to discover it. The meeting point, the shared tree, the registration and MSDP
all disappear ([RFC 8815 §3.2.1](https://www.rfc-editor.org/rfc/rfc8815.html#section-3.2.1)). The
cost moves to the application, which must learn the source's address some other way. Here the
set-top boxes are simply told.

In **any-source multicast** (ASM) the receiver asks only for the group, so the routers need a place
to meet: a **rendezvous point** (RP).

1. The source's router registers new sources at the RP.
2. The receivers' routers send (\*,G) joins towards the RP.
3. The first packets travel down this **shared tree**, through the RP.
4. Once the receiver's router has seen the source's address, it joins the source directly: the
   **shortest-path tree**.
5. It then **prunes** that source off the shared tree: it asks the routers there to stop sending that
   source's data its way. This "RP-bit" prune is written (S,G,rpt).

Why switch trees at all? The RP may be far out of the way, so the first path can be a long detour.
The shared tree finds the source, and the shortest-path tree delivers it well
([RFC 7761 §3.3](https://www.rfc-editor.org/rfc/rfc7761.html#section-3.3)). The price is a second
set of state in the routers, and a moment when both copies arrive.

**Anycast RP and MSDP.** One RP is one point of failure. With **anycast RP** (RFC 3446), two routers
hold the same RP address, and the IGP brings every router to the nearest one. A source may then
register at one RP while a receiver joins at the other. So the RPs tell each other their sources over
**MSDP**. MSDP is a TCP session (port 639) carrying Source-Active (SA) messages: (source, group,
originating RP). Each RP passes SAs on to its other peers.

Without anycast RP, PIM allows only one active RP for each group. All registrations land on it,
receivers far away take a detour through it, and when it fails, everyone waits for the replacement
([RFC 3446 §2](https://www.rfc-editor.org/rfc/rfc3446.html#section-2)). In the lesson's own reasoning,
sharing one address means that failover is just a routing change. The price is MSDP itself, which keeps
the RPs' views in step.

With many RPs, a **mesh group** saves messages. Members pass each other's SAs to peers outside the
group, but not inside it. Regional 1's two RPs are plain peers instead. FRR's pimd once crashed when
one MSDP peer was in a mesh group and another was not, a bug fixed after FRR 10.4
([FRR pull request 20900](https://github.com/FRRouting/frr/pull/20900)).

**MSDP between networks.** MSDP also joins RPs of different ASes. Each domain keeps its own RP and
learns the other's sources. An SA is accepted only from the peer on the path towards the RP that
created it: the peer-RPF check. Policy can also filter what crosses. Here 239.0.0.0/8
(administratively scoped) stays home.

The gain is independence: no network has to rely on an RP that another one runs
([RFC 3618 §1](https://www.rfc-editor.org/rfc/rfc3618.html#section-1)). The cost is that MSDP floods
every active source to every domain, whether or not anyone there is listening. RFC 8815 names that
among the reasons why MSDP was never extended to IPv6 and stayed an Experimental protocol
([RFC 8815 §2.2.1](https://www.rfc-editor.org/rfc/rfc8815.html#section-2.2.1)).

**MBGP and the RPF lookup.** The RPF check uses routes. But the multicast path between two networks
need not be the unicast one. Here unicast from ISP 1 to Regional 1 crosses IXP-1, and IXP-1's peering
LAN runs no PIM. BGP's **ipv4 multicast** family (MBGP, RFC 4760) carries routes used only for that
check. They fill the Multicast Routing Information Base (MRIB).

FRR 10.4's `rpf-lookup-mode` says where PIM looks (FRR PIM documentation):

| Mode | Where PIM looks |
|---|---|
| `mrib-then-urib` (the default, used here) | the MRIB first, then the unicast table |
| `mrib-only`, `urib-only` | only that one table |
| `lower-distance`, `longer-prefix` | both, and compares the two routes |

## The network

```mermaid
flowchart TB
  acme["acme · VPN sites"] --- A
  globex["globex · VPN sites"] --- C
  O["Origin · AS64506<br/>web server, ns1"] --- B
  A["T1-A · AS64496<br/>MPLS LDP"] ---|peering| B["T1-B · AS64497<br/>SR-MPLS"]
  B ---|peering| C["T1-C · AS64498<br/>SRv6"]
  A ---|peering| C
  CDN["CDN · AS64505<br/>6 PoPs + caches, anycast"] --- A & B & C
  R1["Regional 1 · AS64499"] --- A & B
  R2["Regional 2 · AS64500"] --- B & C
  R3["Regional 3 · AS64501"] --- C & A
  X1["IXP-1 · route servers"] --- R1 & R2 & CDN
  X2["IXP-2 · route servers"] --- R3 & CDN
  H["AS64507"] --- R3
  I1["ISP 1 · AS64502"] --- R1 & R2 & X1
  I2["ISP 2 · AS64503"] --- R2 & R3 & X1 & X2
  I3["ISP 3 · AS64504"] --- R3 & R1 & X2
```

| Network | AS | Routers | Inside |
|---|---|---|---|
| T1-A, T1-B, T1-C | 64496, 64497, 64498 | 8 each: `p1`-`p4` (P routers; `p1`, `p2` route reflectors), `pe1`-`pe4` (edges) | IS-IS, iBGP via the reflectors; LDP, SR-MPLS or SRv6. Peering with each other at `pe3` and `pe4` |
| Regional 1-3 | 64499-64501 | `r1`-`r4` | Open Shortest Path First (OSPF), full iBGP mesh. `r1`, `r2` buy transit; `r3`, `r4` sell it. Regional 1 also runs PIM: anycast RP 198.18.64.100 on `r1` and `r3`, the studio on `r2`, a viewer on `r4` |
| ISP 1-3 | 64502-64504 | `border1`, `border2`, `core1`, `core2` (route reflectors), `bng1`, `bng2` | OSPF; subscribers on the BNGs; resolver on `core1`. ISP 1: PIM, its RP on `border1`, IGMPv2, MSDP and MBGP with `reg1-r3`. ISP 2: PIM-SSM, IGMPv3, the IPTV headend on `core2` |
| CDN | 64505 | `pop1`-`pop6` | each PoP on its own: a transit provider, some on an IXP, a cache |
| Origin | 64506 | `origin-router` | `origin-web` (203.0.113.10), `ns1` (203.0.113.53) |
| IXP-1, IXP-2 | 64508, 64509 | `rs1`, `rs2` (route servers) and a switch | peering LANs 198.19.10.0/24 and 198.19.20.0/24 |
| AS64507 | 64507 | `as64507` | a customer of Regional 3 |
| acme, globex | 65001-65002, 65011-65012 | `ce1`, `ce2` | VPN sites on T1-A and T1-C |

### Addresses

| Prefix | What |
|---|---|
| `198.18.(16x).0/20`, `2001:db8:x::/48` | AS number *x* in the spec (T1-A 1, T1-B 2, T1-C 3, regionals 4-6, ISPs 7-9, CDN 10, origin 11, AS64507 12) |
| `198.18.(16x).0/24` | that AS's loopbacks; `.(16x+1).0/24` its internal links |
| `198.19.0.0/24` | links between networks (a /31 each) |
| `192.0.2.0/24`, `2001:db8:10::/48` | the CDN's anycast prefix; `www.shop.example` is 192.0.2.80 and 2001:db8:10::80 |
| `203.0.113.0/24`, `2001:db8:11::/48` | the hosting network: the origin (.10), ns1 (.53), the game server (.20) |
| `100.64.(10k+b).0/24` | ISP *k*'s subscribers on BNG *b* (ISPs 1 and 2); CGNAT pools `198.18.(16x+3).0/28` and `.16/28` |
| `198.18.148.0/24`, `198.18.149.0/24` | ISP 3's subscribers on BNGs 1 and 2: public addresses, no CGNAT |
| `2001:db8:x:c::/64` | a LAN's IPv6, for IPv4 `198.18.c.0/24` or `100.64.c.0/24` |
| `2001:db8:ffff::` + the IPv4 address | every infrastructure address's IPv6 twin (`198.19.0.4` is `2001:db8:ffff::c613:4`) |
| `fc00:0:n::/48` | T1-C router *n*'s SRv6 locator |
| `198.18.66.0/24`, `198.18.67.0/24` | Regional 1's studio and viewers' LANs; `198.18.64.100` its anycast RP |
| `198.18.132.0/24` | ISP 2's IPTV headend (`198.18.132.10`) |
| `232.2.2.1`-`232.2.2.3` | ISP 2's IPTV channels (SSM) |
| `233.251.243.1` | the studio's channel: a GLOP group (RFC 3180), 233.*x*.*y*.0/24 where *x*.*y* is the AS number (64499 = 251.243) |
| `239.64.1.1` | the studio's internal feed, administratively scoped: never leaves Regional 1 |

### The applications

| Server | Runs |
|---|---|
| `isp1-user1` … `isp3-user2` | a home user: DHCP and stateless address autoconfiguration (SLAAC), opens `https://www.shop.example/` every 10 s (`/var/log/browse.log`) |
| `isp1-dns` … `isp3-dns` | each ISP's recursive resolver (unbound) |
| `ns1`, `ns2` | authoritative for `shop.example` (nsd) |
| `cdn-cache1` … `cdn-cache6` | nginx: TLS for the anycast address, a 30 s cache, the origin behind it |
| `origin-web` | the shop's page |
| `rpki` | the RPKI validator (stayrtr), on T1-B's services LAN and on both IXP LANs |
| `acme-pc1`, `acme-pc2`, `globex-pc1`, `globex-pc2` | the VPN customers' sites |
| `isp2-headend` | IPTV: sends 232.2.2.1-3 for ever (iperf) |
| `reg1-studio` | sends 233.251.243.1 and 239.64.1.1 for ever (iperf) |
| `reg1-viewer`, `isp1-user1`, `isp2-user1`, `isp2-user2` | watch a channel from boot. `tv` shows what is on; `tv on GROUP [SOURCE]` changes channel; `tv off` leaves |

## Watch

The lab carries seventeen flows (`lab.yaml`, `flows:`), each the life of one packet. The three game
flows also offer **Try a fault**. One click pulls a cable on the flow's path. The viewer then measures
the outage and draws the old and new paths.

| Flow | What it shows |
|---|---|
| `page-load` | a home user to the nearest cache: CGNAT, peering at an IXP, anycast |
| `dns-lookup` | the question before the page: the user's resolver, inside the ISP |
| `cache-miss` | a cache fetching from the origin across two tier-1s: LDP labels, then SR labels |
| `page-load-v6` | the same page over IPv6, with no NAT |
| `vpn-mpls` | acme's sites over T1-A: two labels |
| `vpn-srv6` | globex's sites over T1-C: IPv4 inside IPv6 |
| `iptv-join` | a set-top box tunes in: an IGMPv3 report, then a PIM (S,G) join hop by hop |
| `iptv-stream` | the channel on its way: one copy per branch |
| `iptv-graft` | a second neighborhood joins the same channel |
| `channel-change` | leave, prune and join: changing channel |
| `studio-shared-tree` | an ASM join towards the anycast RP |
| `studio-msdp-sa` | register, then MSDP Source-Active messages, inside Regional 1 and across to ISP 1 |
| `studio-spt` | the switch to the shortest-path tree, and the RP-bit prune |
| `inter-as-join` | a home in ISP 1 joins Regional 1's channel: MSDP and MBGP |
| `game-isp3` | online game 1: three friends in three ISPs play on one server; this one has a public address, 10 routers through T1-B's SR core |
| `game-isp1` | online game 2: the friend behind ISP 1's CGNAT; the answers come back by a shorter path |
| `game-isp2` | online game 3: the friend in ISP 2, in and out of T1-B on one router |

A good first look is a page load from a home user, and which cache answers:

```bash node=isp1-user1
curl -sk -D - -o /dev/null https://www.shop.example/; tail -3 /var/log/browse.log
```

Then where the packets go:

```bash node=isp1-user1
traceroute -n -q 1 -w 1 192.0.2.80
```

## Investigate

Answer each from the live network. The command is a starting point, not the whole answer.

1. **Which cache do ISP 1's users reach: PoP 1's, PoP 2's, or both? Both PoPs are on IXP-1.**
   `show bgp ipv4 unicast 192.0.2.0/24` on `isp1-border1`, `ixp1-rs1` and `ixp1-rs2`, then
   `show ip route 192.0.2.80` on `isp1-border1`. Each route server has the prefix from both PoPs. It
   keeps one by a tie-break (the older path, or the lower router ID). So the answer can change from
   one start of the lab to the next.
2. **What does T1-A send Regional 1, and what does Regional 1 send T1-B?** `show bgp ipv4 neighbors
   198.19.0.12 advertised-routes` on `t1a-pe1`; find Regional 1's session on `t1b-pe1`. Check the
   communities with `show bgp ipv4 unicast 203.0.113.0/24` on `reg1-r1`.
3. **What did CGNAT do to your connection?** On `isp1-bng1`: `conntrack -L -n` while a user loads the
   page. How many subscribers could share one public address?
4. **Which label does T1-B use for `t1b-pe2`, on every router?** `show mpls table` on `t1b-pe4`,
   `t1b-p1` and `t1b-p4`. Do the same for `t1a-pe4`'s loopback in T1-A. Why do T1-A's labels differ
   from router to router?
5. **What does RPKI say about each route to the CDN?** `show bgp ipv4 unicast 192.0.2.0/24` on
   `t1a-pe1`, then `show rpki prefix-table`. What would T1-A do with a route the table says is invalid?
6. **What is an SRv6 segment identifier (SID)?** `show bgp ipv4 vpn` on `t1c-pe1`, then
   `ip -6 route show | grep seg6local` on `t1c-pe2`. FRR installs the SIDs in the main table, not in
   `table local`. Which address means "VRF globex"?
7. **Who watches what, and where is each channel copied?** `show ip mroute` on `isp2-core2` and
   `reg1-r2`, `show ip igmp groups` on `isp1-bng1`. On `reg1-r4`, why does the (\*,G) entry point
   one way and the studio's (S,G) another?
8. **How does ISP 1 know the studio exists, and which way does it fetch it?** `show ip msdp sa` on
   `isp1-border1` and `reg1-r1`, then `show ip rpf 198.18.66.10` and `show ip route 198.18.66.10` on
   `isp1-border1`. Why do the two answers differ, and what happens to 239.64.1.1?

## Summary

- BGP tells other networks which prefixes a network can reach and through which ASes. It has no built-in
  way to check that a claim is true.
- Policy follows money: prefer routes from customers, then peers, then providers, and pass peers' and
  providers' routes to customers only. Breaking the second rule is a route leak.
- A route server at an exchange means each member needs only two BGP sessions instead of one to every
  other member. The traffic itself goes straight from member to member.
- Anycast leads each user to the PoP that BGP prefers, which need not be the physically closest one. You
  loaded the shop's page from a home, saw which cache answered, and traced the path to it.
- Route origin validation checks whether the AS at the end of the path may announce the prefix, and here
  routers drop the routes that fail. It doesn't check the rest of the path.
- CGNAT lets many homes share a public IPv4 address, told apart by port. In this lab IPv6, and ISP 3's
  public addresses, need no translation.
- LDP, SR-MPLS and SRv6 are three ways to let core routers forward traffic without knowing Internet or
  customer routes.
- Multicast trees grow from the receivers towards the source. SSM names the source; ASM finds it at a
  rendezvous point, and MSDP tells other rendezvous points about it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Transit | Carrying a customer's traffic to and from the whole Internet, for money | Scenario |
| Gao-Rexford model | Prefer customers' routes, then peers', then providers', and pass on to peers and providers only your own and your customers' | Concepts: Customers, peers and providers |
| Route leak | Sending one provider's routes on to another provider | Concepts: Customers, peers and providers |
| Route server | A server at an exchange that passes on members' routes with the next hop unchanged | Concepts: Internet exchanges and route servers |
| Anycast | One prefix announced from several places; BGP picks which one a user reaches | Concepts: Anycast |
| Route origin validation (ROV) | Marking each route valid, invalid or not found by comparing its origin AS with the RPKI's list | Concepts: RPKI and route origin validation |
| Carrier-grade NAT (CGNAT) | An ISP translating many subscribers to a few public IPv4 addresses | Concepts: CGNAT |
| Broadband network gateway (BNG) | The subscribers' first router, where their session ends | Concepts: CGNAT; From the home to the BNG |
| Provider edge (PE) and P router | The edge router that knows the Internet's routes, and the core router that only needs to reach the PEs | Concepts: Three ways across a core |
| Reverse path forwarding (RPF) check | Accepting multicast data only on the interface that leads back to its source | Concepts: Multicast and IGMP |
| Rendezvous point (RP) | The router where sources and receivers of an any-source group meet | Concepts: SSM and ASM |
| Multicast Source Discovery Protocol (MSDP) | How rendezvous points tell each other which sources are active | Concepts: Anycast RP and MSDP |

## Verify

```bash
labctl check big-the-internet
```

This lab is informational for now: the network starts healthy and stays that way until you change
it. The checks are baselines that pass once it has converged. Hands-on challenges come in a later
release.

## Further consideration

- **ROV at scale.** How much of the Internet must validate before a hijack stops spreading? Try it:
  turn ROV off on one tier-1 and watch which networks' routes to the CDN change.
- **Leaks and peer locks.** Some networks also filter on AS paths ("a route from this peer may never
  contain these tier-1s"). The BGP Role capability (RFC 9234) lets two routers agree on their
  relationship and mark leaked routes automatically: look for `local-role` in FRR.
- **IPv6-only access.** Some mobile networks give users only IPv6 and translate to IPv4 at the edge
  (NAT64 with DNS64). What would ISP 1 need for that?
- **Losing an RP.** Pull `reg1-r3`'s plug in the viewer, or pause it. `reg1-r4` now finds the RP
  address at `r1`: watch its (\*,G) re-home with `show ip pim rp-info` and `show ip mroute`. What
  happens to ISP 1's channel, whose only MSDP peer was `reg1-r3`, and how would you protect it?
- **IPv6 multicast.** FRR also has pim6d and MLD, IGMP's IPv6 twin. An IPv6 group can even carry its
  RP's address inside itself (embedded RP, RFC 3956), which makes inter-domain ASM work without MSDP.
- **Traffic engineering.** The CDN can steer users between PoPs with AS-path prepending or with
  communities its providers offer. Which knobs do you see in this lab's policies?

## Reference

- RFC 4271, A Border Gateway Protocol 4 (BGP-4), §9.1.1 and §9.1.2.2: route selection (Concepts fold): https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2.2
- RFC 1997, BGP Communities Attribute
- CIDR Report, daily analysis of the BGP routing table (report for January 1, 2027: 80,276 ASes in the routing system; Table History: about 1.1 million IPv4 prefixes at the end of December 2026) (Introduction): https://www.cidr-report.org/as2.0/
- Gao and Rexford, "Stable Internet Routing Without Global Coordination", 2001
- RFC 7947, Internet Exchange BGP Route Server, §2.2.1 (NEXT_HOP passed unmodified): https://www.rfc-editor.org/rfc/rfc7947.html#section-2.2.1; RFC 7948, Internet Exchange BGP Route Server Operations
- RFC 6480, An Infrastructure to Support Secure Internet Routing (RPKI); RFC 6811, BGP Prefix Origin Validation
- RFC 8210, The RPKI to Router Protocol, Version 1, §9 (RTR transport and port 323): https://www.rfc-editor.org/rfc/rfc8210.html#section-9
- RFC 6598, IANA-Reserved IPv4 Prefix for Shared Address Space; RFC 6888, Common Requirements for
  Carrier-Grade NATs; RFC 8305, Happy Eyeballs Version 2
- RFC 7761, PIM Sparse Mode; RFC 4607, Source-Specific Multicast for IP; RFC 3376, IGMP Version 3
- RFC 3618, MSDP; RFC 3446, Anycast RP using PIM and MSDP; RFC 4760, Multiprotocol Extensions for
  BGP-4; RFC 3180, GLOP Addressing in 233/8; RFC 2365, Administratively Scoped IP Multicast
- RFC 5036, LDP Specification; RFC 8402, Segment Routing Architecture; RFC 8667, IS-IS Extensions for
  Segment Routing; RFC 8986, SRv6 Network Programming; RFC 9252, BGP Overlay Services Based on SRv6
- RFC 4364, BGP/MPLS IP Virtual Private Networks
- RFC 7454, BGP Operations and Security
- RFC 9234, Route Leak Prevention Using Roles in BGP, §3.1 (peering relationships, the Gao-Rexford model; BGP roles in Further consideration): https://www.rfc-editor.org/rfc/rfc9234.html#section-3.1
- RFC 5737, RFC 2544, RFC 3849 and RFC 5398: documentation and benchmarking address and AS number ranges
- FRR PIM documentation, `rpf-lookup-mode`: https://docs.frrouting.org/en/latest/pim.html
- FRR IS-IS documentation, segment routing: https://docs.frrouting.org/en/latest/isisd.html
- FRR 10.4 BGP documentation, Route Selection (starts with the weight check): https://docs.frrouting.org/en/stable-10.4/bgp.html#route-selection
- RFC 6146 (NAT64) and RFC 6147 (DNS64), for IPv6-only access
- RFC 3956, Embedding the RP Address in an IPv6 Multicast Address (no MSDP for IPv6)
- Paula Jabloner, "The Two-Napkin Protocol", Computer History Museum blog, March 4, 2015 (how BGP began): https://computerhistory.org/blog/the-two-napkin-protocol/
- RFC 1105, A Border Gateway Protocol (BGP), June 1989 (why TCP; the AS list): https://www.rfc-editor.org/rfc/rfc1105.html
- Lixin Gao and Jennifer Rexford, "Stable Internet Routing Without Global Coordination", IEEE/ACM Transactions on Networking 9(6), December 2001: https://www.cs.princeton.edu/~jrex/papers/ton01-stable.pdf
- RFC 1997 (August 1996), why routes are grouped with communities: https://www.rfc-editor.org/rfc/rfc1997.html
- RFC 7908, Problem Definition and Classification of BGP Route Leaks, §3.1 (why a leaked route is preferred): https://www.rfc-editor.org/rfc/rfc7908.html#section-3.1
- RFC 7947 §2.3 (path hiding on a route server): https://www.rfc-editor.org/rfc/rfc7947.html#section-2.3
- RFC 1546, Host Anycasting Service, November 1993: https://www.rfc-editor.org/rfc/rfc1546.html
- RFC 4786, Operation of Anycast Services, §3.1 (load is hard to balance) and §4.1 (which services suit anycast): https://www.rfc-editor.org/rfc/rfc4786.html#section-4.1
- Akamai, "Company history" (the 1995 challenge and the founding in 1998): https://www.akamai.com/company/company-history
- RIPE Network Coordination Centre, "YouTube Hijacking", a case study of February 24, 2008: https://www.ripe.net/about-us/news/youtube-hijacking-a-ripe-ncc-ris-case-study/
- RFC 6811 §1 (origin validation only partially meets the need): https://www.rfc-editor.org/rfc/rfc6811.html#section-1
- RFC 8210 §1 (a protocol simple enough for existing routers): https://www.rfc-editor.org/rfc/rfc8210.html#section-1
- RFC 6269, Issues with IP Address Sharing, §1 (the end of the central IPv4 pool): https://www.rfc-editor.org/rfc/rfc6269.html#section-1
- RFC 6269 §5.2 and §13.1 (incoming connections; blocking by shared address): https://www.rfc-editor.org/rfc/rfc6269.html#section-13.1
- FRR pull request 20900, "pimd: fix msdp mesh group SA crash": https://github.com/FRRouting/frr/pull/20900
- RFC 8402 §3.1.2 (the same segment routing global block on all nodes): https://www.rfc-editor.org/rfc/rfc8402.html#section-3.1.2
- RFC 4786 §3.1 (load balancing between anycast nodes is difficult): https://www.rfc-editor.org/rfc/rfc4786.html#section-3.1
- RFC 6598 §3 (why private addresses don't work between a CGNAT and homes) and RFC 6888 §4 (logging): https://www.rfc-editor.org/rfc/rfc6598.html#section-3
- RFC 2516, A Method for Transmitting PPP Over Ethernet (PPPoE), §1: https://www.rfc-editor.org/rfc/rfc2516.html#section-1
- RFC 3031, Multiprotocol Label Switching Architecture, §2.1 (one look at the destination) and §3.14 (labels are local): https://www.rfc-editor.org/rfc/rfc3031.html#section-2.1
- RFC 5036 §2.2.1 (label spaces: one per platform on ordinary links): https://www.rfc-editor.org/rfc/rfc5036.html#section-2.2.1
- RFC 8402 §1 and §3.1.2 (state only at the ingress; the same label block on all routers): https://www.rfc-editor.org/rfc/rfc8402.html#section-1
- RFC 5443, LDP IGP Synchronization, §1 (a link without labels is a black hole): https://www.rfc-editor.org/rfc/rfc5443.html#section-1
- RFC 8754, IPv6 Segment Routing Header, §4.2 (transit nodes forward by destination address): https://www.rfc-editor.org/rfc/rfc8754.html#section-4.2
- RFC 8200 §3 (the IPv6 header) and RFC 3032 §2.1 (a 4-byte label entry): https://www.rfc-editor.org/rfc/rfc8200.html#section-3
- RFC 2547, BGP/MPLS VPNs, March 1999 (Rosen and Rekhter, Cisco Systems): https://www.rfc-editor.org/rfc/rfc2547.html
- RFC 4364 §1.3 (overlapping address spaces), §1.6 (no encryption) and §15 (customers' routes kept out of the core): https://www.rfc-editor.org/rfc/rfc4364.html#section-15
- RFC 1112, Host Extensions for IP Multicasting, August 1989 (Deering, Stanford University): https://www.rfc-editor.org/rfc/rfc1112.html
- RFC 7761 §3.3 (why receivers switch to the shortest-path tree): https://www.rfc-editor.org/rfc/rfc7761.html#section-3.3
- RFC 3446 §2 (limits of a single RP): https://www.rfc-editor.org/rfc/rfc3446.html#section-2
- RFC 3618 §1 (each domain keeps its own RP): https://www.rfc-editor.org/rfc/rfc3618.html#section-1
- RFC 8815, Deprecating Any-Source Multicast (ASM) for Interdomain Multicast, §2.2.1, §3.2.1 and §4.1: https://www.rfc-editor.org/rfc/rfc8815.html#section-4.1
- RFC 6996, Autonomous System (AS) Reservation for Private Use (the VPN sites' AS numbers): https://www.rfc-editor.org/rfc/rfc6996.html
