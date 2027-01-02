# Hybrid DNS and private access: who answers a name in the cloud

## Introduction

**What it is.** The Domain Name System (DNS) turns names into addresses, and every program that opens a
connection by name asks it first. In a data center you choose the DNS servers, so you know who answers. In a cloud, every virtual machine (VM) already has a
resolver it didn't choose, run by the provider, at an address you can't log in to. It answers public names,
the provider's own names, and any private zone you tied to that network.

The trouble starts when two worlds
must see each other's names: a VM in a Virtual Private Cloud (VPC) needs `db.corp.example`, which only the
data center's server knows, and a laptop in the office needs `api.cloud.corp.example`, which only the cloud
knows.

Hybrid DNS is the set of pieces, in Amazon Web Services (AWS), Azure and Google Cloud, that lets each side ask
the other. Private access to services uses the same
pieces to point a public service's name at an address inside your own network.

**Where it came from.** Amazon launched Route 53 on December 5, 2010, as "a programmable Domain Name
Service" for zones you own ([Jeff Barr, AWS News Blog, 2010](https://aws.amazon.com/blogs/aws/amazon-route-53-the-aws-domain-name-service/)).
The name, AWS says, "comes from the fact that DNS servers respond to queries on port 53"
([Amazon Route 53 features](https://aws.amazon.com/route53/features/)). The resolver inside each VPC was not
officially named until 2018. Shaun Ray of AWS remembered it from his first VPC as "a magical address at
10.0.0.2" that resolved public and private names with no input from the customer, and on November 19,
2018 AWS "officially named the .2 DNS resolver" Route 53 Resolver, in the same announcement that added the
endpoints and rules of Parts 3 and 4 ([Shaun Ray, AWS News Blog, 2018](https://aws.amazon.com/blogs/aws/new-amazon-route-53-resolver-for-hybrid-clouds/)).

Until November 2018 AWS had no managed way to send names between a VPC and a data center. Announcing Resolver
endpoints and conditional forwarding rules, Shaun Ray wrote of names that had to resolve across a private
connection: "Back then we needed to build DNS servers and provide forwarders to achieve this."

The new
pieces, he wrote, save "the overhead of managing, operating and maintaining additional DNS infrastructure",
and the rules "can be shared across multiple accounts using AWS Resource Access Manager", the start of
Part 6 ([Shaun Ray, AWS News Blog, 2018](https://aws.amazon.com/blogs/aws/new-amazon-route-53-resolver-for-hybrid-clouds/)).
The price at launch, in the same post: queries the resolver answers inside the VPC stayed free, while an
endpoint's network interfaces were billed by the hour and queries through a rule or an endpoint by the
million.

Microsoft announced Azure DNS Private Resolver in preview on May
17, 2022 and generally available on October 18, 2022, both times through Sergio Figueiredo, Principal
Product Manager ([Azure Blog, preview](https://azure.microsoft.com/en-us/blog/announcing-azure-dns-private-resolver-now-in-preview/)).
The general availability post names the problem it removed: you can query private zones from on-premises,
and the other way, "without deploying virtual machine-based DNS servers" ([Azure Blog, general availability](https://azure.microsoft.com/en-us/blog/announcing-azure-dns-private-resolver-general-availability/)).
AWS in 2018 and Azure in 2022 arrived at the same split: an inbound door, an outbound door, and rules.

Jeff Barr announced the VPC endpoint for Amazon S3 on May 11, 2015
([Jeff Barr, AWS News Blog, 2015](https://aws.amazon.com/blogs/aws/new-vpc-endpoint-for-amazon-s3/)). AWS
PrivateLink followed on November 8, 2017, in a guest post by Colm MacCárthaigh, Senior Engineer for Amazon VPC
([AWS News Blog, 2017](https://aws.amazon.com/blogs/aws/new-aws-privatelink-endpoints-kinesis-ec2-systems-manager-and-elb-apis-in-your-vpc/)). The launch of the resolver's query logs and its DNS firewall is told in Part 7.

The behavior underneath is plain DNS, set out in standards older than any cloud. Who wrote Request for Comments (RFC) 3927, the link-local addresses, is in a fold in Part 2 of
`cloud-hybrid-primer`. RFC 9499, the DNS terminology, is by P. Hoffman and K. Fujiwara (March 2024). Mark Andrews set out the rules
of negative caching in RFC 2308 (March 1998). RFC 7766, DNS over the Transmission Control Protocol (TCP), is by J. Dickinson, S. Dickinson,
R. Bellis, A. Mankin and D. Wessels (March 2016).

**Where it's used today.** Every query a cloud VM makes starts at the provider's resolver, so this is not an
optional extra: the pieces in this module decide what each VM can find. Large organizations with many
accounts and VPCs keep zones, rules and endpoints in one hub and share them with the spokes, a design both
AWS and Microsoft document (AWS whitepaper, *Building a Scalable and Secure Multi-VPC AWS Network
Infrastructure*; Microsoft Learn, *Azure Private Endpoint DNS integration scenarios*). Part 6 covers it.

**Where this lesson fits.** This reading opens the `cloud-dns` module of Cloud networking, which comes after
`cloud-hybrid`: every hybrid query here rides the virtual private network (VPN) built there. The labs that follow build each piece in
turn, in the `resolve` series: `cloud-dns-resolve-vpc-resolver`, `cloud-dns-resolve-split-horizon`,
`cloud-dns-resolve-outbound-forwarding`, `cloud-dns-resolve-inbound-endpoint`,
`cloud-dns-resolve-private-endpoints` and `cloud-dns-resolve-query-logging`. The module ends with
`cloud-dns-troubleshooting`.

## Before you start

This module builds on lessons from three places, and doesn't teach them again:

- **Networking:** `basics-reading-dhcp-dns` and `basics-dns`: the Domain Name System (DNS), with its stub,
  recursive and authoritative servers, delegation, caching and `dig`. The labs here run the same two programs `basics-dns` does: Unbound as the
  resolver and NSD as the authoritative server.
- **Cybersecurity:** `cyber-dns-email`, above all `dnsmail-primer` (why a resolver trusts whoever answers
  first). A forwarding rule decides whom your resolver trusts for a domain, so the same question comes back
  here.
- **Cloud networking:** `cloud-foundations` and `platform-reading-cloud`: a Virtual Private Cloud (VPC), its
  subnets and route tables, security groups and network access control lists (ACLs), the network address
  translation (NAT) gateway, the transit gateway and the site-to-site virtual private network (VPN). Every
  query in this module from a cloud to a data center rides a VPN or a private circuit you met there.

## The big picture

The providers solve the Introduction's two-worlds problem with three pieces, under different names: **private zones** tied to networks,
**resolver endpoints** (addresses in your subnets where queries enter or leave the provider's resolver), and
**forwarding rules** (which domain goes where). A fourth piece, **private endpoints**, uses the same private
zones to make a public service's name point at an address inside your subnet. This reading covers all four
in Amazon Web Services (AWS), Azure and Google Cloud, then shows how PYITE builds them.

```mermaid
flowchart LR
  subgraph A["VPC A 10.10.0.0/16"]
    V1["app1"] --> R1["VPC resolver<br/>10.10.0.2"]
    OUT["outbound endpoint"]
    IN["inbound endpoint"]
  end
  subgraph B["VPC B 10.20.0.0/16"]
    V2["app2"] --> R2["VPC resolver<br/>10.20.0.2"]
  end
  subgraph D["data center 172.16.0.0/16"]
    DNS["corp DNS server<br/>172.16.0.53"]
    PC["office laptop"] --> DNS
  end
  R1 -.-> OUT
  OUT -->|"VPN"| DNS
  DNS -->|"VPN"| IN
  IN -.-> R1
```

The drawing is the shape of this module's labs: two VPCs, a data center joined by a VPN, and endpoints in
VPC A. The addresses are the labs' own.

```show
title: "A name only the data center knows"
text: "Simulated: app1 in VPC A asks for db.corp.example before any forwarding is set up, then after."
simplifies: "One resolver box stands for the provider's resolver in every zone, and the VPN is one link."
stage:
  nodes:
    app1: {at: [80, 160], kind: host, label: "app1 10.10.1.10"}
    res: {at: [330, 160], kind: server, label: "VPC resolver 10.10.0.2"}
    out: {at: [580, 160], kind: router, label: "outbound endpoint"}
    corp: {at: [860, 160], kind: server, label: "corp DNS 172.16.0.53"}
    net: {at: [330, 20], kind: cloud, label: "public DNS"}
  links: [app1-res, res-out, {out-corp: VPN}, res-net]
tables:
  "answer app1 gets":
    columns: [when, answer]
    rows: []
simulate:
  - caption: "app1 asks its resolver for db.corp.example. With no rule for corp.example, the resolver treats it as a public name and asks the Internet's servers."
    send: [{from: app1, to: res, label: "A db.corp.example?"}, {from: res, to: net, label: "recursion", at: 0.8}]
  - caption: "The public servers have never heard of corp.example, so app1 gets NXDOMAIN, 'no such name'."
    send: [{from: net, to: res, label: NXDOMAIN, color: "#c92a2a"}, {from: res, to: app1, label: NXDOMAIN, color: "#c92a2a", at: 0.8}]
    tables: {"answer app1 gets": {set: [["no rule", "NXDOMAIN"]]}}
  - caption: "Now a forwarding rule sends corp.example to the data center's server, through the outbound endpoint and across the VPN."
    send: [{path: [app1, res, out, corp], label: "A db.corp.example?"}]
  - caption: "The data center's server answers from its own zone, and the answer comes back the same way."
    send: [{path: [corp, out, res, app1], label: "172.16.5.20", color: "#2b8a3e"}]
    tables: {"answer app1 gets": {set: [["rule for corp.example", "172.16.5.20"]]}}
```

## Concepts for this lesson

- **VPC resolver.** The recursive resolver the provider runs for every network. AWS calls it the Route 53
  VPC Resolver; it was called Route 53 Resolver until Route 53 Global Resolver was introduced, and the
  Amazon VPC User Guide still uses the old name (Route 53 Developer Guide, *What is Route 53 VPC
  Resolver?*). This module writes Route 53 VPC Resolver, or the VPC resolver for short; "Resolver" with a
  capital R, as in Resolver endpoint, is the same AWS service. Azure calls it
  Azure-provided DNS, Google Cloud reaches it through the metadata server.
- **Private zone.** A DNS zone the provider's resolver answers only for the networks you tie it to: AWS
  *associates* a private hosted zone with VPCs, Azure *links* a private DNS zone to virtual networks
  (VNets), Google Cloud *authorizes* VPC networks to use a private zone.
- **Resolver endpoint.** A network interface with an address in your subnet through which queries enter
  (inbound) or leave (outbound) the provider's resolver.
- **Forwarding rule.** "Queries for this domain go to these servers." It is the cloud's form of a
  conditional forwarder, the same idea as Unbound's `forward-zone`.
- **Split horizon** (AWS: split-view). One name, two answers: a private one inside your networks, a public
  one for the Internet.
- **Private endpoint.** A way to reach a provider's service privately. An *interface* endpoint puts an
  address for the service in your subnet; a *gateway* endpoint adds a route instead (Part 5).

## Part 1 — The resolver every VPC already has

**Why.** A VM needs a resolver before you configure anything, or nothing would start. The provider hands
out one through DHCP (Dynamic Host Configuration Protocol), at an address that works in every network
whatever its address range.

**How.** In AWS the resolver sits at three addresses: `169.254.169.253`, `fd00:ec2::253` for IPv6, and the
VPC's primary IPv4 range plus two, so `10.10.0.2` in a `10.10.0.0/16` VPC.

The queries never show on your
network, you can't filter them with security groups or network ACLs, and the resolver only accepts
recursive queries, the kind that ask it to find the whole answer (Amazon VPC User Guide, *Understanding Amazon DNS*).

It answers three kinds of name by
itself: the VPC's own instance names, records in private hosted zones, and public names, which it looks up
on the Internet (Route 53 Developer Guide, *What is Route 53 VPC Resolver?*).

**Why a link-local address works everywhere.** The address 169.254.169.253 sits in 169.254.0.0/16, the IPv4
link-local block of RFC 3927, meant for hosts that have no other way to
get an address. Its central rule is that a packet to or from that block "MUST NOT be sent to any router
for forwarding" ([RFC 3927 §2.7](https://www.rfc-editor.org/rfc/rfc3927.html#section-2.7)).

AWS doesn't say why
it chose such an address. What the rule gives it is an address that only ever means something on the VM's
own link: every VPC can use the same one, whatever its range, and no router outside the VPC carries
traffic to it.

Azure uses one address everywhere, `168.63.129.16`, a virtual Internet Protocol (IP) address of the host the VM runs on. It
resolves public Internet names, and of the private names only those of your own resources: Microsoft calls
this filtered name resolution (Microsoft Learn, *Azure Virtual Network Name Resolution Guide*).

The address
ignores user-defined routes and isn't subject to network security groups unless you name the
`AzurePlatformDNS` service tag (Microsoft Learn, *What is IP address 168.63.129.16?*).

Google Cloud VMs ask the metadata server, the provider's own server at `169.254.169.254`, which follows the network's
name resolution order (Cloud DNS, *DNS server policies*).

| | AWS | Azure | Google Cloud |
|---|---|---|---|
| resolver address seen by the VM | `169.254.169.253`, or VPC base + 2 | `168.63.129.16` | `169.254.169.254` |
| what the data center sends queries to instead | a Resolver inbound endpoint (Part 4) | a DNS Private Resolver inbound endpoint (Part 4) | an inbound server policy's entry points (Part 4) |

All three addresses are special: they mean "the provider's host", not a machine in your subnet. That is why
the data center can't simply send queries to them, which Part 4 solves. AWS says it outright: forwarding
private queries to a VPC's base + 2 address from on-premises is not supported.

```show
title: "Three resolvers, one job"
text: "Simulated: the same query from a VM in each cloud, and the address it goes to."
simplifies: "Each provider's resolver is one box; in reality it runs on the host or in every zone."
stage:
  nodes:
    vma: {at: [80, 40], kind: host, label: "AWS VM"}
    vmz: {at: [80, 180], kind: host, label: "Azure VM"}
    vmg: {at: [80, 320], kind: host, label: "Google Cloud VM"}
    ra: {at: [500, 40], kind: server, label: "169.254.169.253"}
    rz: {at: [500, 180], kind: server, label: "168.63.129.16"}
    rg: {at: [500, 320], kind: server, label: "169.254.169.254"}
  links: [vma-ra, vmz-rz, vmg-rg]
tables:
  "what each resolver is":
    columns: [cloud, resolver]
    rows: []
simulate:
  - caption: "The AWS VM sends its query to 169.254.169.253, or to its VPC's base + 2, which is the same resolver. Security groups never see it."
    send: [{from: vma, to: ra, label: "A www.example.com?"}]
    tables: {"what each resolver is": {set: [["AWS", "Route 53 VPC Resolver"]]}}
  - caption: "The Azure VM sends it to 168.63.129.16, the virtual address of its host, the same in every region."
    send: [{from: vmz, to: rz, label: "A www.example.com?"}]
    tables: {"what each resolver is": {set: [["Azure", "Azure-provided DNS"]]}}
  - caption: "The Google Cloud VM asks the metadata server, which applies the network's resolution order: private zones first, then public DNS."
    send: [{from: vmg, to: rg, label: "A www.example.com?"}]
    tables: {"what each resolver is": {set: [["Google Cloud", "metadata server, Cloud DNS"]]}}
  - caption: "In the end each VM gets an answer from a resolver it never configured. None of the three addresses is reachable from outside the cloud."
```

**Predict.** A team blocks all outbound User Datagram Protocol (UDP) port 53 in an AWS security group on app1. Does app1 lose DNS?

The answer: no. Traffic to the VPC resolver isn't filtered by security groups or network ACLs, so the rule
has no effect on it.

```quiz
question: "A VPC is 10.10.0.0/16. Which address does app1 use if its DHCP options point it at the VPC's own DNS server?"
choices:
  - text: "10.10.0.2, or 169.254.169.253, which reach the same resolver"
    correct: true
    why: "AWS places the VPC resolver at the primary range plus two and at the link-local 169.254.169.253."
  - text: "10.10.0.1, the VPC router"
    why: "Base + 1 is the VPC router's address; the resolver is at base + 2."
  - text: "168.63.129.16"
    why: "That is Azure's platform address, not AWS's."
```

## Part 2 — Private zones, association and split horizon

**Why.** You want `api.cloud.corp.example` to resolve for your VMs without publishing it on the Internet.
A private zone does that, and the tie between zone and network decides who sees it.

**How.** An AWS private hosted zone answers only queries from VPCs associated with it, or arriving through
an inbound endpoint; from anywhere else the name is resolved on the Internet as usual (Route 53, *Working
with private hosted zones*). Both VPC attributes `enableDnsSupport` and `enableDnsHostnames` must be true.

When zones overlap, the resolver picks the **most specific match**: for `seattle.accounting.example.com`
it prefers `accounting.example.com` over `example.com`. If the matching private zone has no such name, the
VPC gets NXDOMAIN ("no such name") and the resolver doesn't try public DNS, unless you turn on the zone's public DNS
fallback (Route 53, *Considerations when working with a private hosted zone*).

That last rule is what makes **split horizon** work, and what makes it bite. Create a public and a private
zone with the same name; VMs in associated VPCs get the private records, the Internet gets the public ones.
A name you forgot to copy into the private zone simply doesn't exist inside.

**An old practice with no standard.** Split horizon is older than the cloud, and still informal. RFC 9499,
the Internet Engineering Task Force (IETF) DNS terminology, says
the terms "split DNS" and "split-horizon DNS" "have long been used in the DNS community without formal
definition", and describes servers that give different answers "depending on the source of the query". A
server feature that can produce it, views, is "not a standardized part of the DNS" ([RFC 9499 §6](https://www.rfc-editor.org/rfc/rfc9499.html#section-6)).

So the protocol doesn't say what a private view should do with a name it lacks. Each provider documents its
own choice, and AWS and Google Cloud both answer NXDOMAIN.

**Why a missing name stays missing for a while.** NXDOMAIN is the DNS's Name Error code: it "signifies that
the domain name referenced in the query does not exist", and it is meaningful only from an authoritative
server ([RFC 1035 §4.1.1](https://www.rfc-editor.org/rfc/rfc1035.html#section-4.1.1)).

Resolvers keep such
negative answers. RFC 2308 sets out the rules, giving the reason that negative
caching "reduces the response time for negative answers" and the traffic between resolvers and servers
([RFC 2308, Abstract](https://www.rfc-editor.org/rfc/rfc2308.html#section-abstract)). The negative answer's lifetime is the smaller of two values
from the zone's start of authority (SOA) record: its minimum field and its own time to live (TTL)
([RFC 2308 §5](https://www.rfc-editor.org/rfc/rfc2308.html#section-5)).

The trade-off: fewer repeated lookups,
but a record you add after a resolver was told "no such name" can stay invisible to that resolver's clients
until that time runs out.

Azure links a private DNS zone to VNets; a link can also register VM names automatically, and a VNet may
have only one such registration zone but many resolution zones (Microsoft Learn, *Virtual network links*).
Google Cloud makes a private zone visible only to authorized VPC networks, picks the zone with the longest
matching suffix, and also returns NXDOMAIN inside when the private zone lacks the record (Cloud DNS, *DNS
zones overview*).

```show
title: "One name, three askers"
text: "Simulated: a private zone example.com is associated with VPC A only; a public zone of the same name exists on the Internet."
simplifies: "One resolver box per VPC; the public zone's servers are one cloud. Addresses are the lab's, the public one from a documentation range."
stage:
  nodes:
    app1: {at: [60, 60], kind: host, label: "app1 in VPC A"}
    app2: {at: [60, 260], kind: host, label: "app2 in VPC B"}
    r1: {at: [340, 60], kind: server, label: "VPC A resolver"}
    r2: {at: [340, 260], kind: server, label: "VPC B resolver"}
    pub: {at: [640, 160], kind: cloud, label: "public example.com"}
    home: {at: [920, 160], kind: host, label: "laptop at home"}
  links: [app1-r1, app2-r2, r1-pub, r2-pub, pub-home]
tables:
  "A shop.example.com":
    columns: [asker, answer, from]
    rows: []
simulate:
  - caption: "app1 asks for shop.example.com. VPC A is associated with the private zone example.com, so the resolver answers from it."
    send: [{from: app1, to: r1, label: "A shop?"}, {from: r1, to: app1, label: "10.10.1.20", color: "#2b8a3e", at: 0.9}]
    tables: {"A shop.example.com": {set: [["app1", "10.10.1.20", "private zone"]]}}
  - caption: "app2 asks the same. VPC B isn't associated, so its resolver ignores the private zone and resolves the name publicly."
    send: [{path: [app2, r2, pub], label: "A shop?"}, {path: [pub, r2, app2], label: "203.0.113.10", color: "#1c7ed6", at: 1.6}]
    tables: {"A shop.example.com": {set: [["app2", "203.0.113.10", "public zone"]]}}
  - caption: "A laptop at home gets the public answer too: the private zone is never on the Internet."
    send: [{from: home, to: pub, label: "A shop?"}, {from: pub, to: home, label: "203.0.113.10", color: "#1c7ed6", at: 0.9}]
    tables: {"A shop.example.com": {set: [["laptop", "203.0.113.10", "public zone"]]}}
  - caption: "app1 asks for www.example.com, which exists only in the public zone. The private zone matches the name and lacks it, so app1 gets NXDOMAIN, not the public answer."
    send: [{from: app1, to: r1, label: "A www?"}, {from: r1, to: app1, label: NXDOMAIN, color: "#c92a2a", at: 0.9}]
    tables: {"A shop.example.com": {set: [["app1, www", "NXDOMAIN", "private zone, no record"]]}}
```

**Predict.** You associate the private zone with VPC B as well. Which of the four answers above change?

Only app2's: it now gets `10.10.1.20` from the private zone. The laptop still gets the public answer, and
app1's `www` lookup still fails until someone adds `www` to the private zone or turns on public fallback.

```quiz
question: "VPC A has two associated private zones, example.com and accounting.example.com. Which zone answers seattle.accounting.example.com?"
choices:
  - text: "accounting.example.com, the most specific match"
    correct: true
    why: "The resolver chooses the zone whose name matches most of the query; example.com is less specific."
  - text: "example.com, because it was created first"
    why: "Creation order plays no part; the longest matching zone name wins."
  - text: "Both, and the resolver merges their records"
    why: "One zone answers. If it lacks the name the VPC gets NXDOMAIN, and the parent zone is not checked."
```

## Part 3 — From the cloud to the data center: outbound endpoints and rules

**Why.** app1 needs `db.corp.example`. Only the data center's server has that zone, and the provider's
resolver can't reach it unless you give it an exit and a rule.

**How.** In AWS an **outbound endpoint** is a set of network interfaces in your subnets that queries leave
from.

A **forwarding rule** names a domain and target addresses, and you associate the rule with VPCs. A
forwarding rule covers the domain **and all its subdomains**. A **system rule** carves a subdomain back out,
so the VPC resolver answers it itself: forward `example.com` but resolve `acme.example.com` locally.

If a
query matches several rules, the resolver uses the **most specific** one. A rule named "Internet Resolver"
handles everything else recursively (Route 53, *Using rules to control which queries are forwarded* and
*Resolving DNS queries between VPCs and your network*).

A rule beats a private hosted zone of the same name:
the query is forwarded, and the zone's records aren't used.

These managed pieces replace DNS servers and forwarders that customers had to build and run themselves
before 2018 (Introduction).

**What "forwarding" means in DNS terms.** Every DNS query carries a Recursion Desired (RD) bit. RFC 9499
defines forwarding as "one server sending a DNS query with the RD bit set to 1 to another server to resolve that query" ([RFC 9499 §6](https://www.rfc-editor.org/rfc/rfc9499.html#section-6)).
That bit "directs the name server to pursue the query recursively"
([RFC 1035 §4.1.1](https://www.rfc-editor.org/rfc/rfc1035.html#section-4.1.1)). It is the same kind of
request a VM sends to the VPC resolver, which only supports recursive queries (Part 1).

**Why both UDP and TCP on port 53.** Every endpoint security group in this module allows both. DNS
messages over UDP "are restricted to 512 bytes"; "Longer messages are truncated",
with a truncation bit set in the header ([RFC 1035 §4.2.1](https://www.rfc-editor.org/rfc/rfc1035.html#section-4.2.1)),
and the client asks again over TCP.

RFC 7766 made TCP "a REQUIRED part of a full DNS protocol
implementation", noting that DNS Security (DNSSEC) and IPv6 have increased response sizes
([RFC 7766 §1](https://www.rfc-editor.org/rfc/rfc7766.html#section-1)). A group that allows only UDP answers
small questions and fails the large ones.

Azure's DNS Private Resolver has an outbound endpoint in a dedicated subnet, and a **DNS forwarding
ruleset** linked to VNets. When several rules match, the **longest suffix** wins; when none matches, Azure DNS
answers (Microsoft Learn, *Azure DNS Private Resolver overview*). Google Cloud uses a **forwarding zone**, a
private zone with no records and a list of targets (Cloud DNS, *Forwarding zones*).

Google Cloud adds a twist. Queries it forwards to a server inside your network or on-premises come from
`35.199.192.0/19`, a range shared by all customers and reachable only from a VPC network or a connected
on-premises network.

The target must reply to that range itself, so the data center needs a route to
`35.199.192.0/19` pointing back over the VPN tunnel or Interconnect attachment (Google Cloud's private circuit) of the VPC the query came
from, through a custom route advertisement on Cloud Router when routing is dynamic, and its firewall must
allow TCP and UDP port 53 from that range.

```show
title: "Which rule wins"
text: "Simulated: VPC A has a forwarding rule for corp.example (to the data center) and a system rule for cloud.corp.example."
simplifies: "The resolver, the rule table and the outbound endpoint are three boxes; the VPN is one link."
stage:
  nodes:
    app1: {at: [60, 160], kind: host, label: "app1 10.10.1.10"}
    res: {at: [320, 160], kind: server, label: "VPC A resolver"}
    out: {at: [580, 160], kind: router, label: "outbound 10.10.9.20"}
    corp: {at: [880, 160], kind: server, label: "corp DNS 172.16.0.53"}
    pz: {at: [320, 340], kind: server, label: "private zones"}
  links: [app1-res, res-out, {out-corp: VPN}, res-pz]
tables:
  "rules on VPC A":
    columns: [domain, type, target]
    rows:
      - [corp.example, forward, 172.16.0.53]
      - [cloud.corp.example, system, "VPC resolver"]
      - [".", "recursive", Internet]
simulate:
  - caption: "db.corp.example matches only the corp.example rule, a forwarding rule. The query leaves through the outbound endpoint to the data center."
    send: [{path: [app1, res, out, corp], label: "A db.corp.example?"}]
  - caption: "The data center's server answers; the resolver caches the answer and returns it to app1."
    send: [{path: [corp, out, res, app1], label: "172.16.5.20", color: "#2b8a3e"}]
  - caption: "api.cloud.corp.example matches both rules. cloud.corp.example is more specific, and it is a system rule, so the VPC resolver answers it from the private zone it holds."
    send: [{from: app1, to: res, label: "A api.cloud…?"}, {from: res, to: pz, label: lookup, at: 0.8}, {path: [pz, res, app1], label: "10.10.1.30", color: "#2b8a3e", at: 1.6}]
  - caption: "In the end each name went where its longest matching rule said: the parent domain to the data center, the carved-out subdomain kept in the cloud."
```

```show
title: "Google Cloud: the reply needs a way home"
text: "Simulated: a forwarding zone sends corp.example to the data center; the query comes from 35.199.192.0/19."
simplifies: "Cloud DNS is one box and the VPN is one link; Cloud Router's BGP session is shown only as the route it adds."
stage:
  nodes:
    vm: {at: [60, 160], kind: host, label: "VM 10.30.1.10"}
    cdns: {at: [340, 160], kind: cloud, label: "Cloud DNS"}
    edge: {at: [620, 160], kind: router, label: "data center edge"}
    corp: {at: [900, 160], kind: server, label: "corp DNS 172.16.0.53"}
  links: [vm-cdns, {cdns-edge: VPN}, edge-corp]
tables:
  "data center edge routes":
    columns: [prefix, next hop]
    rows:
      - [10.30.0.0/16, VPN tunnel]
simulate:
  - caption: "The VM asks the metadata server for db.corp.example. The forwarding zone matches, and Cloud DNS sends the query from an address in 35.199.192.0/19, not from the VM."
    send: [{path: [vm, cdns, edge, corp], label: "from 35.199.192.x"}]
  - caption: "The server replies to 35.199.192.x. The edge has a route for the VPC's range but none for 35.199.192.0/19 through the tunnel, so the reply never reaches Cloud DNS."
    send: [{from: corp, to: edge, label: "reply", color: "#c92a2a", drop: "no route back"}]
  - caption: "Cloud Router advertises 35.199.192.0/19 over the VPN's BGP session, as a custom route advertisement."
    tables: {"data center edge routes": {set: [["35.199.192.0/19", VPN tunnel]]}}
  - caption: "Now the reply follows the tunnel back, and the VM gets its answer."
    send: [{path: [corp, edge, cdns, vm], label: "172.16.5.20", color: "#2b8a3e"}]
```

**Predict.** In AWS you also create a private hosted zone `corp.example`, associated with VPC A, holding a
test record. Does app1 now see that record, or the data center's answer?

The data center's. A forwarding rule for the same domain takes precedence over the private hosted zone,
so the query is forwarded and the zone's record is never read.

```quiz
question: "A forwarding rule sends example.com to the data center. Which queries from an associated VPC does it forward?"
choices:
  - text: "example.com and every name under it, unless a more specific rule says otherwise"
    correct: true
    why: "Forwarding rules cover a domain and its subdomains; a more specific rule, such as a system rule, overrides it for its own subdomain."
  - text: "Only the name example.com itself"
    why: "A rule matches the domain and all its subdomains, not one name."
  - text: "Every query from the VPC"
    why: "Only a rule for '.' covers everything, and even then some AWS names stay local."
```

```quiz
question: "A Google Cloud forwarding zone sends queries to an on-premises server. Lookups time out, yet the server's log shows the queries arriving. What is the likely cause?"
choices:
  - text: "The data center has no route back to 35.199.192.0/19 over the VPN"
    correct: true
    why: "The queries come from that range; without a route for it through the tunnel, the replies go elsewhere and Cloud DNS never sees them."
  - text: "The VM's address isn't allowed by the on-premises firewall"
    why: "The VM's address never reaches the server: Cloud DNS sends the query from 35.199.192.0/19."
  - text: "Forwarding zones only work toward servers with public addresses"
    why: "Servers on-premises are reached privately over Cloud VPN or Interconnect; public targets are a different type."
```

## Part 4 — From the data center to the cloud: inbound endpoints

**Why.** A laptop in the office needs `api.cloud.corp.example`, which lives in a private zone. Part 1
showed that the provider's resolver addresses can't be reached from outside, so the data center needs an
address of its own to send queries to.

**How.** An AWS **inbound endpoint** is a set of network interfaces with addresses in your VPC's subnets.
Your data center's resolver gets a conditional forwarder for the cloud's domain pointing at those
addresses; queries arrive over the VPN or Direct Connect (AWS's private circuit) and the VPC resolver answers them, private zones
included (Route 53, *What is Route 53 VPC Resolver?*).

The VPC that holds the endpoint is the one whose view
the query gets, so the private zone must be associated with that VPC.

Azure's inbound endpoint is an address in a subnet delegated only to `Microsoft.Network/dnsResolvers`; you
enter it in the on-premises conditional forwarder (Microsoft Learn, *Azure DNS Private Resolver
overview*).

Google Cloud's **inbound server policy** creates entry points: one internal address taken from
each subnet's primary range. The query is tied to the VPC and region of the VPN tunnel or attachment that
received it, and the entry points can't be reached across VPC Network Peering, so a peered network needs its
own policy and a **peering zone** (Cloud DNS, *DNS server policies*).

A peering zone lets one network look up
names the way another network would, one way only (Cloud DNS, *DNS zones overview*).

```show
title: "The office asks the cloud"
text: "Simulated: the corp DNS server has a conditional forwarder for cloud.corp.example to the inbound endpoint 10.10.9.10 in VPC A."
simplifies: "The inbound endpoint and the VPC resolver are separate boxes; in AWS the endpoint's interfaces hand queries straight to the resolver."
stage:
  nodes:
    pc: {at: [60, 160], kind: host, label: "office laptop"}
    corp: {at: [320, 160], kind: server, label: "corp DNS 172.16.0.53"}
    inb: {at: [600, 160], kind: router, label: "inbound 10.10.9.10"}
    res: {at: [880, 160], kind: server, label: "VPC A resolver"}
  links: [pc-corp, {corp-inb: VPN}, inb-res]
tables:
  "corp DNS forwarders":
    columns: [domain, forward to]
    rows:
      - [cloud.corp.example, 10.10.9.10]
simulate:
  - caption: "The laptop asks its own resolver, the corp DNS server, for api.cloud.corp.example."
    send: [{from: pc, to: corp, label: "A api.cloud…?"}]
  - caption: "The conditional forwarder matches, so the server sends the query across the VPN to the inbound endpoint's address, an ordinary address in a VPC A subnet."
    send: [{from: corp, to: inb, label: "A api.cloud…?"}]
  - caption: "The endpoint hands it to the VPC resolver. VPC A is associated with the private zone cloud.corp.example, so the resolver answers from it."
    send: [{from: inb, to: res, label: "A api.cloud…?"}]
  - caption: "The answer goes back the same way. Sending the query to 10.10.0.2 directly would not be supported: the endpoint is the door."
    send: [{path: [res, inb, corp, pc], label: "10.10.1.30", color: "#2b8a3e"}]
```

**Predict.** The private zone `cloud.corp.example` is associated with VPC B only, and the inbound endpoint
sits in VPC A. What does the laptop get?

NXDOMAIN, or the public answer if one exists: the query is answered with VPC A's view, which doesn't include
that zone. Either associate the zone with VPC A, or put the endpoint in VPC B.

```quiz
question: "Why does the data center forward to an inbound endpoint instead of to the VPC's base + 2 address?"
choices:
  - text: "The VPC resolver's addresses only serve VMs inside the VPC; the endpoint gives the data center an ordinary address to reach"
    correct: true
    why: "AWS doesn't support forwarding to base + 2 from on-premises; an inbound endpoint is an interface in your subnet that hands queries to the resolver."
  - text: "Base + 2 only answers public names"
    why: "Base + 2 answers private zones too, but only for queries from inside the VPC."
  - text: "The inbound endpoint is faster because it caches more"
    why: "The point is reachability, not speed; the endpoint passes queries to the same resolver."
```

## Part 5 — Private access to services: interface and gateway endpoints

**Why.** A VM in a private subnet with no NAT gateway still needs to reach a provider service, such as
CloudWatch or a storage bucket, without the Internet. There are two ways, and only one of them uses DNS.

**How.** An AWS **interface endpoint** (AWS PrivateLink) creates a network interface in each subnet you
pick, with an address from that subnet. With **private DNS** on, AWS creates a hidden private hosted zone
holding the service's normal name, for example `monitoring.us-east-2.amazonaws.com`, pointing at the
endpoint's addresses.

Applications keep using the public name and now reach the endpoint. The VPC needs DNS
hostnames and DNS resolution on, and the data center reaches the endpoint by name through Resolver
endpoints and rules (AWS PrivateLink Guide, *Access AWS services through AWS PrivateLink*).

It is Part 2's private
zone again, made for you.

A **gateway endpoint**, for Amazon S3 and DynamoDB only, changes no name. It adds a route to your subnet
route tables: destination the service's prefix list (a named set of the service's address ranges), target the endpoint.

Longest prefix match makes it beat
a `0.0.0.0/0` route to the internet gateway for that service in the same region (AWS PrivateLink Guide,
*Gateway endpoints*).

**Two generations, two designs.** The gateway endpoint came first, in 2015. Until
then, to reach public resources such as S3 from a VPC "you had to use an Internet Gateway, and
potentially manage some NAT instances", and with the endpoint the service's public names "will continue
to work as expected. The Endpoint simply changes the way in which the requests are routed"
([Jeff Barr, AWS News Blog, 2015](https://aws.amazon.com/blogs/aws/new-vpc-endpoint-for-amazon-s3/)).

AWS PrivateLink, the interface endpoint, followed in 2017. Its launch post compares the two: the older kind is "very much like connecting a virtual
cable between your VPC and the AWS service", but "the endpoint remains outside of your VPC", while
PrivateLink endpoints are created inside it, with addresses from your subnets
([AWS News Blog, 2017](https://aws.amazon.com/blogs/aws/new-aws-privatelink-endpoints-kinesis-ec2-systems-manager-and-elb-apis-in-your-vpc/)).

**What being inside buys, and what it costs.** The same post lists the gains: security groups can manage
access to the endpoint, and it can be reached from your premises over AWS Direct Connect.

The cost is a
name problem. The service's usual name still points at public addresses, so, in the post's words,
"Because PrivateLink endpoints will use IP addresses from my VPC, I have the option to over-ride DNS for
the AWS service DNS name by using VPC Private DNS". That override is the hidden private zone above, and
the reason this DNS module covers endpoints at all.

Azure's **private endpoint** works like the interface endpoint: the public name is a canonical name (CNAME) record, an alias, into a
`privatelink` zone, and a private DNS zone linked to your VNet holds the private address (Microsoft Learn,
*Azure Private Endpoint private DNS zone values*).

Azure **service endpoints** are closer to gateway
endpoints: names keep resolving to public addresses, and traffic takes a route over Azure's backbone
(Microsoft Learn, *Virtual network service endpoints*).

```show
title: "Two endpoints, two ways to change the path"
text: "Simulated: app1 in a private subnet reaches a monitoring service through an interface endpoint, and a storage service through a gateway endpoint."
simplifies: "The service sides are one box each; the hidden private zone and the prefix list are shown as table rows."
stage:
  nodes:
    app1: {at: [60, 160], kind: host, label: "app1 10.10.1.10"}
    res: {at: [320, 20], kind: server, label: "VPC A resolver"}
    vr: {at: [320, 160], kind: router, label: "VPC router"}
    eni: {at: [600, 60], kind: host, label: "endpoint 10.10.2.15"}
    mon: {at: [880, 60], kind: cloud, label: "monitoring service"}
    s3: {at: [880, 280], kind: cloud, label: "storage service"}
  links: [app1-res, app1-vr, vr-eni, eni-mon, vr-s3]
tables:
  "what changed":
    columns: [endpoint, changed, entry]
    rows: []
simulate:
  - caption: "app1 looks up monitoring.us-east-2.amazonaws.com. The endpoint's hidden private zone answers with the endpoint's address in app1's own VPC."
    send: [{from: app1, to: res, label: "A monitoring…?"}, {from: res, to: app1, label: "10.10.2.15", color: "#2b8a3e", at: 0.9}]
    tables: {"what changed": {set: [["interface", "DNS", "monitoring… A 10.10.2.15"]]}}
  - caption: "app1 connects to 10.10.2.15, an ordinary address in a subnet, and the endpoint carries the traffic to the service."
    send: [{path: [app1, vr, eni, mon], label: "TCP 443"}]
  - caption: "For storage, DNS still returns the service's public addresses. The route table has a gateway endpoint route for the service's prefix list."
    tables: {"what changed": {set: [["gateway", "route", "pl-… via vpce-…"]]}}
  - caption: "The prefix list route is more specific than 0.0.0.0/0, so the packet goes to the gateway endpoint, not to a NAT gateway. One endpoint changed a name, the other changed a route."
    send: [{path: [app1, vr, s3], label: "TCP 443"}]
```

**Predict.** An office laptop looks up `monitoring.us-east-2.amazonaws.com` through the corp DNS server,
which forwards only `cloud.corp.example` to the cloud. Which address does it get?

The public one. The hidden private zone answers only inside the VPC; to give the office the endpoint's
address, the corp DNS server needs a forwarder for that name to the inbound endpoint.

```quiz
question: "Which endpoint makes a service's usual name resolve to an address in your own subnet?"
choices:
  - text: "An interface endpoint with private DNS, through a private zone for the service's name"
    correct: true
    why: "The hidden private hosted zone points the public name at the endpoint's network interfaces."
  - text: "A gateway endpoint"
    why: "A gateway endpoint changes no name; it adds a prefix-list route to your route tables."
  - text: "Both, the same way"
    why: "Only the interface endpoint uses DNS; the gateway endpoint uses routing."
```

## Part 6 — Many accounts, one set of names

**Why.** Parts 2 to 4 used one account and two VPCs. A real company has dozens of accounts, one or more VPCs
in each, and one data center. If every VPC had its own outbound endpoint, its own copy of every rule and
its own copy of every zone, the copies would drift apart, and every new VPC would start with no names. So
large AWS estates keep DNS in one place and share it out.

**How.** Three AWS tools do the sharing, each for a different piece.

- **Resolver rules are shared with AWS Resource Access Manager (RAM).** A central networking account owns
  the outbound endpoint and the forwarding rules and shares the rules with other accounts. An account a
  rule is shared with associates it with its VPCs like its own rule, but can't change or delete it (Route 53
  Developer Guide, *Managing forwarding rules*).
- **A private hosted zone is associated across accounts in two steps.** The zone's owner authorizes the
  other account's VPC, then the VPC's owner makes the association; the console can do neither (Route 53
  Developer Guide, *Associating an Amazon VPC and a private hosted zone that you created with different AWS
  accounts*). In OpenTofu: `aws_route53_vpc_association_authorization` on the zone's side,
  `aws_route53_zone_association` on the VPC's.
- **A Route 53 Profile bundles the lot.** A Profile holds private hosted zones, Resolver rules, DNS
  Firewall rule groups, interface endpoints and query logging configurations, is shared through RAM, and
  an update reaches every VPC it is associated with (Route 53 Developer Guide, *What are Amazon Route 53
  Profiles?*).

The same idea serves interface endpoints. Part 5's private DNS works only in the endpoint's own VPC, so a
company with one set of endpoints in a shared services VPC turns private DNS **off**, makes its own private
hosted zone named like the service (`monitoring.us-east-1.amazonaws.com`) with an alias record to the
endpoint, and associates that zone with every spoke VPC (the VPCs around the hub, joined to it by a transit gateway).

The spokes reach the endpoint through the transit
gateway; the data center forwards those names to an inbound endpoint (AWS whitepaper *Building a Scalable
and Secure Multi-VPC AWS Network Infrastructure*, "Centralized access to VPC private endpoints"). The price:
one endpoint policy now covers every spoke.

Azure's version: link one private DNS zone, such as `privatelink.database.windows.net`, to the hub and every
spoke VNet, never a second zone of the same name.

The data center's server forwards the **public** zone,
`database.windows.net`, not the `privatelink` one, to the DNS Private Resolver's inbound endpoint, which asks
Azure DNS; a DNS server of your own in a VNet forwards to `168.63.129.16` instead (Microsoft Learn, *Azure
Private Endpoint DNS integration scenarios*; *Azure Virtual Network Name Resolution Guide*).

```show
title: "One endpoint, many VPCs"
text: "Simulated: a VM in a spoke VPC looks up a service whose interface endpoint lives in the shared services VPC."
simplifies: "One spoke, one endpoint address, one transit gateway; the alias record is drawn as a plain A record."
stage:
  nodes:
    vm: {at: [60, 80], kind: host, label: "spoke VM"}
    res: {at: [60, 280], kind: server, label: "spoke's VPC resolver"}
    tgw: {at: [400, 80], kind: router, label: "transit gateway"}
    ep: {at: [720, 80], kind: host, label: "endpoint 10.0.5.20"}
    svc: {at: [940, 80], kind: cloud, label: "monitoring"}
  links: [vm-res, vm-tgw, tgw-ep, ep-svc]
tables:
  "the zone monitoring.us-east-1.amazonaws.com":
    columns: [setting, value]
    rows:
      - ["endpoint's private DNS", "off"]
      - ["owner", "shared services account"]
      - ["associated with", "hub VPC, every spoke VPC"]
simulate:
  - caption: "The spoke VM asks its own VPC's resolver. The zone you made for the service's name is associated with the spoke, so the resolver answers with the endpoint's address in the hub."
    send: [{from: vm, to: res, label: "A monitoring…?"}, {from: res, to: vm, label: "10.0.5.20", color: "#2b8a3e", at: 0.9}]
  - caption: "The VM connects to 10.0.5.20. Its route table sends the hub's range to the transit gateway, which carries the packet to the endpoint."
    send: [{path: [vm, tgw, ep, svc], label: "TCP 443"}]
  - caption: "Had private DNS stayed on, the zone AWS makes would answer only inside the hub VPC, and the spoke would get the service's public address."
```

**Predict.** A new account's VPC joins the transit gateway, but nobody associates the zone with it. What does
a VM there get for `monitoring.us-east-1.amazonaws.com`, and does its traffic reach the endpoint?

The public answer: its resolver doesn't serve the zone. The traffic then follows the public address, to a
NAT gateway if there is one, or nowhere, even though a route to the endpoint exists. Name and route both
have to be in place.

```quiz
question: "A central account shares a forwarding rule for corp.example with your account through AWS RAM. What can you do with it?"
choices:
  - text: "Associate it with your VPCs; you can't change or delete it"
    correct: true
    why: "AWS documents that the account a rule is shared with associates it like its own rule but can't change or delete it."
  - text: "Edit its target addresses for your VPCs only"
    why: "Only the owner can change the rule, and a change applies wherever it is associated."
  - text: "Nothing until you create an outbound endpoint of your own"
    why: "The shared rule keeps using the owner's outbound endpoint."
```

```quiz
question: "Why does the hub pattern for interface endpoints turn the endpoint's private DNS off?"
choices:
  - text: "The zone AWS makes for private DNS works only in the endpoint's own VPC, so you make your own zone and associate it with the spokes"
    correct: true
    why: "AWS's whitepaper says the managed private hosted zone only works within the endpoint's VPC; a zone of your own can be associated with every spoke."
  - text: "Private DNS costs extra per spoke"
    why: "The reason is reach, not price: the managed zone can't be associated with other VPCs."
  - text: "Private DNS breaks the transit gateway's routes"
    why: "Private DNS changes names, not routes."
```

<details class="deeper"><summary>Going deeper: the details of sharing rules, zones and Profiles</summary>

**Shared rules.** A rule can be shared with accounts, an organizational unit or the whole organization. If
the owner deletes or stops sharing it, the VPCs that used it carry on with their remaining rules, as if it
had been disassociated (Route 53 Developer Guide, *Managing forwarding rules*). Queries still leave through
the owner's outbound endpoint, so the spokes need a path to it, usually a transit gateway.

**Profiles.** A VPC can have up to two Profiles, each with a priority from 100 to 9900, lower first. When a
query matches both a Profile's rule and the VPC's own rule, the more specific name wins, and on a tie the
VPC's own setting wins (Route 53 Developer Guide, *What are Amazon Route 53 Profiles?*).

**Cross-account zones.**
The authorization (`create-vpc-association-authorization`, one per VPC) is the zone owner's half of the
decision, and the association (`AssociateVPCWithHostedZone`) is the VPC owner's. AWS recommends deleting
the authorization afterwards: deleting it doesn't touch the association, but the VPC's owner can't quietly
re-associate later, for example after someone removed the association on purpose (Route 53 Developer Guide,
*Associating an Amazon VPC and a private hosted zone that you created with different AWS accounts*). One
more trap from the same page: `GetHostedZone` lists only associations made directly, not those a VPC gets
through a Route 53 Profile. To see every zone a VPC uses, ask the Profile too
(`ListProfileResourceAssociations`).

</details>

## Part 7 — Limits, logs and a DNS firewall

**Why.** The VPC resolver is a service you don't run, so you can't watch its central processing unit (CPU) or read its logs by
default. Three things matter once real traffic arrives: how much it will take, how you see what it did, and
how you stop a VM from asking for names it shouldn't.

**How.**

**A limit per network interface.** Traffic to the link-local services is capped at 1,024 packets per
second, and the cap can't be raised. The resolver's queries count together with the Instance Metadata
Service, the time service and Windows licensing; over the cap, the resolver rejects traffic (Amazon VPC
User Guide, *Understanding Amazon DNS*, "DNS quotas").

The Amazon Elastic Compute Cloud (EC2) guide says the maximum is per network
interface and counts the drops as `linklocal_allowance_exceeded` in `ethtool -S eth0`, read from the Elastic Network Adapter (ENA) driver (*Monitor network
performance for ENA settings on your EC2 instance*).

An application that never caches answers sees random
timeouts, not an error.

**Query logging.** Resolver query logging records queries from the VPCs you pick, from the data center
through an inbound endpoint, out through an outbound endpoint, and those DNS Firewall acted on: VPC, source
address and instance, time, name, type, response code and answer, sent to CloudWatch Logs, S3 or Firehose.

An answer from the resolver's cache is not logged, so
the log counts unique lookups, not how often a VM asked (Route 53 Developer Guide, *Resolver query logging*).

**Why AWS added the log.** The launch post
gives the customers' reasons: "Some wanted the logs so that they could be compliant with regulations,
others wished to monitor DNS querying behavior, so they could spot security threats. Others simply wanted
to troubleshoot application issues that were related to DNS" ([AWS News Blog, 2020](https://aws.amazon.com/blogs/aws/log-your-vpc-dns-queries-with-route-53-resolver-query-logs/)).

**DNS Firewall.** Route 53 Resolver DNS Firewall filters the queries VMs send through the VPC resolver:
rule groups of domain lists, each with an action, associated with VPCs. Deny known bad domains, or deny all
but the ones you trust.

AWS names the main reason: DNS exfiltration (smuggling data out), a compromised instance hiding data in
the names it looks up (Route 53 Developer Guide, *Using DNS Firewall to filter outbound DNS traffic*). It
sees only what passes through the VPC resolver, so a DNS server of your own that resolves on the Internet by
itself is outside its reach.
```show
title: "What the resolver sees, logs and blocks"
text: "Simulated: three queries from one VM through the VPC resolver, with query logging and a DNS Firewall rule group on the VPC."
simplifies: "The firewall, the resolver and the log are separate boxes here; in AWS they are features of one service. Times are left out."
stage:
  nodes:
    vm: {at: [60, 160], kind: host, label: "app VM"}
    fw: {at: [330, 160], kind: router, label: "DNS Firewall"}
    res: {at: [600, 160], kind: server, label: "VPC resolver"}
    log: {at: [600, 20], kind: server, label: "query log"}
    net: {at: [900, 160], kind: cloud, label: "public DNS"}
  links: [vm-fw, fw-res, res-log, res-net]
tables:
  "the query log":
    columns: [query, logged as]
    rows: []
simulate:
  - caption: "The VM asks for www.example.com. No rule matches, the resolver looks it up and logs it: name, type, source address, NOERROR, the answer."
    send: [{path: [vm, fw, res, net], label: "A www.example.com?"}]
    tables: {"the query log": {set: [["www.example.com, 1st", "NOERROR, answer"]]}}
  - caption: "Asked again within the TTL, the resolver answers from its cache. Nothing new appears in the log."
    send: [{path: [vm, fw, res], label: "A www.example.com?"}, {path: [res, fw, vm], label: "cached", color: "#2b8a3e", at: 1.2}]
  - caption: "The VM asks for a long, odd name under a domain on the firewall's block list. The rule's action blocks it, the VM gets the block response, and the log records the firewall's action."
    send: [{from: vm, to: fw, label: "A x7f3….bad.example?", color: "#c92a2a", drop: "blocked"}]
    tables: {"the query log": {set: [["x7f3….bad.example", "firewall: BLOCK"]]}}
```

**Predict.** An application reports DNS timeouts at peak hours only. The resolver's query log shows nothing
unusual. What two things do you check on the instance?

Whether the instance caches DNS answers at all, and the `linklocal_allowance_exceeded` counter in
`ethtool -S`: dropped packets never reach the resolver, so the log can't show them, and an answer from a
cache isn't logged either.

```quiz
question: "An instance sends more than 1,024 packets per second to 169.254.169.253 and the metadata service together. What happens?"
choices:
  - text: "Packets over the limit are dropped, and the ENA counter linklocal_allowance_exceeded goes up"
    correct: true
    why: "AWS documents a 1,024 PPS limit to link-local services per network interface that can't be raised; the ENA driver counts the drops."
  - text: "AWS raises the limit automatically for large instance types"
    why: "AWS states this quota cannot be increased."
  - text: "The queries move to base + 2, which has no limit"
    why: "Base + 2 is the same resolver; the limit is on the instance's traffic to it."
```

```quiz
question: "A VM asks the VPC resolver for the same name twice within its TTL. How many entries does Resolver query logging write?"
choices:
  - text: "One, because answers from the resolver's cache are not logged"
    correct: true
    why: "AWS documents that query logging logs only unique queries, not those answered from the cache."
  - text: "Two, one per query"
    why: "The second query is answered from the cache and not logged."
  - text: "None until the TTL expires"
    why: "The first query, which the resolver had to resolve, is logged."
```

<details class="deeper"><summary>Going deeper: caching against the limit, and why a DNS firewall sits on the resolver</summary>

**Caching.** A local cache on the instance keeps repeated lookups off the link-local path. Microsoft gives
the same advice for Azure-provided DNS, which throttles each VM's queries (Microsoft Learn, *Azure Virtual
Network Name Resolution Guide*). The EC2 guide notes the packet limit doesn't apply to custom DNS
resolvers, but a server of your own that forwards to the VPC resolver sends its queries down the same
capped path.

**DNS Firewall's place.** DNS Firewall can also block names in private hosted zones, endpoint names
included, and works alongside AWS Network Firewall, which filters network and application traffic (Route 53
Developer Guide, *Using DNS Firewall to filter outbound DNS traffic*).
A filter that matches addresses and ports sees UDP port 53 going to the VPC resolver and nothing more: it
can't tell a lookup for `www.example.com` from one that carries data in its first label. The resolver reads
every name, so it is the place to decide. That is why DNS Firewall is a feature of the Route 53 VPC Resolver,
and why AWS notes that Network Firewall has no visibility into the queries the resolver makes (Route 53
Developer Guide, *Using DNS Firewall to filter outbound DNS traffic*).

**Where the log and the firewall came from.** Resolver query logging arrived on August 27, 2020, with a launch post by Martin Beeby
([AWS News Blog, 2020](https://aws.amazon.com/blogs/aws/log-your-vpc-dns-queries-with-route-53-resolver-query-logs/)).

**Filtering at the resolver is older than the cloud.** Paul Vixie and Vernon Schryver designed DNS
Response Policy Zones (RPZ) in 2009, and Schryver wrote the first patch adding it to BIND that year
([draft-vixie-dnsop-dns-rpz-00 §10](https://datatracker.ietf.org/doc/html/draft-vixie-dnsop-dns-rpz-00#section-10)).
Their draft describes policy kept "inside a specially constructed DNS zone", which a recursive server uses
to return modified answers, and calls the result "DNS Firewalls" (same draft, Abstract).

AWS announced
Route 53 Resolver DNS Firewall on March 31, 2021, saying "Customers have asked for finer control over the
DNS queries that resources within their VPCs are allowed to make", some of them worried about data
smuggled out through DNS queries ([AWS What's New, 2021](https://aws.amazon.com/about-aws/whats-new/2021/03/introducing-amazon-route-53-resolver-dns-firewall/)).
AWS doesn't say whether RPZ shaped its design; the shared idea is the place, the resolver.

</details>

## Part 8 — The other side of a private endpoint

**Why.** Part 5 was the consumer's view. Someone built that service, and the same products let you offer
your own service to other VPCs or companies without routing between the networks.

**How.**

**AWS: an endpoint service.** The provider puts a Network Load Balancer in front of its service and
creates a VPC endpoint service on it. Nobody can connect until the provider grants permission to AWS
principals, and it accepts connection requests automatically or one by one; a request it doesn't accept
carries no traffic.

Allowing everyone and accepting every request makes the load balancer public, though it
has no public address.

The consumer's interface endpoint gets names under `vpce.amazonaws.com`; a private
DNS name of the provider's own, once it proves it owns the domain, keeps the service's usual name (AWS
PrivateLink Guide, *Share your services through AWS PrivateLink*; *Configure an endpoint service*).

The provider never routes to the consumer's network. In Azure and Google Cloud the consumer's address is
translated to the provider's NAT addresses, so overlapping ranges don't matter, and the provider needs
proxy protocol to log who connected.

**What proxy protocol does.** The PROXY protocol answers the problem that relaying brings: "Relaying TCP connections
through proxies generally involves a loss of the original TCP connection parameters such as source and
destination addresses, ports, and so on" ([The PROXY protocol, §1](https://www.haproxy.org/download/1.8/doc/proxy-protocol.txt)).
The sender prepends a short header with the original addresses to each connection, before any data.
Version 2, a binary format, is the version Azure and Google Cloud name below.

The cost is on the receiving side: it "MUST be configured to only receive the
protocol" and must not guess whether a header is there, which the specification says prevents sharing a
port between public and private access, since guessing would let untrusted parties spoof their addresses
(same document, §2).

<details class="deeper"><summary>Going deeper: where the PROXY protocol came from</summary>

Willy Tarreau of HAProxy Technologies wrote the first version of the PROXY
protocol specification on October 29, 2010. The binary format was added on June 21, 2012, and a 2014 revision
extended version 2 ([The PROXY protocol](https://www.haproxy.org/download/1.8/doc/proxy-protocol.txt)).

</details>

```show
title: "Offering a service through a private endpoint"
text: "Simulated: a consumer in another account asks for a connection to an AWS endpoint service, the provider accepts it, and the first request arrives."
simplifies: "One consumer, one endpoint address, one load balancer target; the private DNS name and its domain check are left out."
stage:
  nodes:
    vm: {at: [60, 160], kind: host, label: "consumer VM"}
    ep: {at: [320, 160], kind: host, label: "endpoint 10.1.2.30"}
    nlb: {at: [620, 160], kind: router, label: "provider's NLB"}
    app: {at: [900, 160], kind: server, label: "provider's service"}
  links: [vm-ep, {ep-nlb: PrivateLink}, nlb-app]
start:
  links: {ep:nlb: blocked}
tables:
  "endpoint service connections":
    columns: [consumer, state]
    rows: []
simulate:
  - caption: "The consumer's account is on the service's allowed principals. It creates an interface endpoint to the service; the request waits for the provider."
    tables: {"endpoint service connections": {set: [["vpce-… (account B)", "pendingAcceptance"]]}}
  - caption: "Before acceptance, the endpoint carries nothing: the VM's connection goes nowhere."
    send: [{path: [vm, ep, nlb], label: "TCP 443", color: "#c92a2a", drop: "not accepted"}]
  - caption: "The provider accepts the request. The connection is now available."
    links: {ep:nlb: up}
    tables: {"endpoint service connections": {set: [["vpce-… (account B)", "available"]]}}
  - caption: "The VM connects to its endpoint's address; the load balancer passes the request to the provider's targets. No route joins the two VPCs."
    send: [{path: [vm, ep, nlb, app], label: "TCP 443", color: "#2b8a3e"}]
```

**Predict.** A provider allows `*` (every AWS principal) on its endpoint service and turns acceptance off.
What has it built?

A service anyone in AWS can reach privately, which AWS describes as a public load balancer, though it has no
public address. Keep acceptance on, or list the principals you trust.

<details class="deeper"><summary>Going deeper: Azure Private Link service and Google Cloud service attachments</summary>

**Azure: Private Link service.** The provider's application sits behind a Standard Load Balancer, and a
Private Link service is created on one of its frontend addresses. Consumer traffic is translated to NAT
addresses from a subnet the provider picks, so the provider's servers see those addresses, not the
consumer's; TCP proxy protocol version 2 can carry the real source and the private endpoint's link ID if
the application parses it. **Visibility** decides who may ask (role-based access only, listed
subscriptions, or anyone with the service's alias), and **auto-approval** lists subscriptions whose
requests are approved without the provider; every other request waits as Pending until the provider
approves or rejects it (Microsoft Learn, *What is Azure Private Link service?*).

**Google Cloud: a service attachment.** The producer publishes a load balancer's forwarding rule through a
service attachment. Consumer traffic is source NATed into a NAT subnet the producer sets aside, and PROXY
protocol version 2 can pass the original source address (Google Cloud, *About published services*).
Consumer accept and reject lists name the projects or networks allowed to connect (Google Cloud, *Manage
security for Private Service Connect producers*). The consumer side is the Private Service Connect
endpoint in the comparison table below: an internal address in the consumer's network, made by a forwarding rule
that points at the service attachment (Google Cloud, *Private Service Connect*).

</details>

```quiz
question: "On an Azure Private Link service, what source address do the provider's servers see for a consumer's connection?"
choices:
  - text: "A NAT address from the subnet the provider chose, unless proxy protocol passes the real one"
    correct: true
    why: "Microsoft documents that consumer traffic is translated to the Private Link service's NAT IP addresses; TCP proxy v2 can carry the consumer's source and link ID."
  - text: "The consumer VM's own private address"
    why: "That address is translated away, which is why overlapping address plans work."
  - text: "The private endpoint's address in the consumer's VNet"
    why: "That address is the consumer's side; the provider sees its own NAT addresses."
```

## Part 9 — How PYITE builds hybrid DNS

**Why.** There is no Route 53 in your lab, so each construct needs a stand-in you can read. The labs use
the two programs you already ran in `basics-dns`, driven by the same pipeline as the rest of the area.

**How.** You write OpenTofu, the tool that turns a file of resources into application programming interface (API) calls, with the AWS provider: `aws_route53_zone` with a `vpc` block,
`aws_route53_record`, `aws_route53_resolver_endpoint`, `aws_route53_resolver_rule` and its association,
`aws_vpc_endpoint`.

moto, the mock of the AWS API, stores them; its documentation marks the hosted zone,
VPC association, record, resolver endpoint, rule and VPC endpoint calls as implemented.

`cloudsync`, the
reconciler, reads them back, and its `dns.py` module works out what each node must hold. The node's agent
writes the Unbound configuration, restarts what changed and logs every command.

**Why two programs.** NLnet Labs describes NSD as authoritative only: it "publishes the zones assigned to it, without handling
recursive resolution" ([NLnet Labs, *About NSD*](https://nlnetlabs.nl/projects/nsd/about/)). The labs use
that split: NSD plays a server that owns zones, Unbound plays a resolver.

<details class="deeper"><summary>Going deeper: where NSD and Unbound come from</summary>

Both are from NLnet Labs. NSD's story starts in 2001, when all 13 DNS root
servers ran BIND-8, "which carried the risk that a single bug could affect all implementations". The
Réseaux IP Européens (RIPE) Network Coordination Centre, which runs the K-root server, asked NLnet Labs for
an implementation "geared especially to rootservers, but not containing any code of existing software".

Unbound followed in 2007: with project members from Nominet, Verisign and Kirei, NLnet Labs built a C
implementation based on a Java package from Verisign and Nominet ([NLnet Labs, *History*](https://nlnetlabs.nl/history/)).

</details>

| Construct | Built with | Faithful to | Differs from the real thing |
|---|---|---|---|
| VPC resolver | a resolver node per VPC (`rsa`, `rsb`): Unbound at base + 2 and `169.254.169.253` | the addresses, recursion | one node, not one per zone |
| private zone, association | the zone as an Unbound `auth-zone`, loaded only on the resolvers of associated VPCs that have both DNS attributes on | answers only inside associated VPCs | a change restarts the VPC's resolver, so its cache starts empty |
| on-premises zone | NSD on the data center's DNS node | an authoritative server you own | |
| resolver endpoints, rules | the endpoints' addresses on the VPC's resolver node; one Unbound per outbound endpoint, sending from its addresses; each rule a `forward-zone` | inbound and outbound split, most specific match | all of a VPC's endpoints share one node; endpoint security groups are not enforced |
| interface endpoint | an address in the consumer subnet on a service node, destination NAT to the service, plus the service's name in the VPC's resolver | an address in your subnet, the name changed by DNS | no endpoint policy, no permissions |
| gateway endpoint | a route to a prefix-list set | route-table based | |
| Azure and Google Cloud | described in comparison tables and show cards, not built | 168.63.129.16, rulesets, `35.199.192.0/19` | moto mocks AWS only |

On the resolver node, `cloudsync` runs one small Unbound that holds the VPC's private zones as `auth-zone`s,
one Unbound per outbound endpoint whose `outgoing-interface` is the endpoint's addresses, and the resolver
itself.

The resolver has one `forward-zone` per name that has a rule or a zone, pointing at whichever wins
for that name; for each query Unbound uses the forward zone that encloses the name most closely, which the
lab's platform tests check.

So the
most specific rule or zone wins, a system rule points back at the zones, and everything else goes to the
lab's stand-in for the Internet's DNS.

The lab's own summary of who wins for each name is on `api` at
`http://127.0.0.1:5001/files/dns.txt`.

```show
title: "A private zone, from tofu apply to the resolver"
text: "Simulated: an aws_route53_zone for cloud.corp.example with VPC A in its vpc block, followed to Unbound on VPC A's resolver node."
simplifies: "One zone, one record, one resolver node; the VPC router is left out. cloudsync runs about once a second; here it is one step."
stage:
  nodes:
    ctl: {at: [60, 80], icon: "⌨", label: "ctl: tofu apply"}
    api: {at: [360, 80], kind: cloud, label: "api: moto"}
    sync: {at: [660, 80], kind: router, label: "api: cloudsync"}
    vr: {at: [660, 280], kind: server, label: "VPC A resolver: Unbound"}
    app1: {at: [360, 280], kind: host, label: "app1 10.10.1.10"}
  links: [ctl-api, api-sync, sync-vr, app1-vr]
tables:
  "the zone, at each step":
    columns: [where, form]
    rows: []
simulate:
  - caption: "OpenTofu's AWS provider sends CreateHostedZone with VPC A, then the record. moto stores both and moves nothing."
    send: [{from: ctl, to: api, label: CreateHostedZone, color: "#1c7ed6"}]
    tables: {"the zone, at each step": {set: [["moto", "private zone, associated: VPC A"]]}}
  - caption: "cloudsync lists the zones, their VPCs and records, and works out that VPC A's resolver needs the zone and VPC B's does not."
    send: [{from: sync, to: api, label: "ListHostedZones", color: "#1c7ed6"}, {from: api, to: sync, label: zones, color: "#1c7ed6", at: 0.6}]
    tables: {"the zone, at each step": {set: [["cloudsync", "resolver of VPC A: cloud.corp.example"]]}}
  - caption: "The resolver node's agent writes the zone file and Unbound's configuration, restarts Unbound, and logs each command."
    send: [{from: sync, to: vr, label: "desired state", color: "#2b8a3e"}]
    tables: {"the zone, at each step": {set: [["Unbound", "auth-zone, forward-zone"]]}}
  - caption: "Now app1, which asks VPC A's resolver, gets the private answer. A VM in VPC B asks its own resolver and would not."
    send: [{from: app1, to: vr, label: "A api.cloud…?"}, {from: vr, to: app1, label: "10.10.1.30", color: "#2b8a3e", at: 0.9}]
```

**Predict.** You remove VPC A from the zone's `vpc` block and apply. What does cloudsync do on VPC A's
resolver, and what does app1 get next?

cloudsync sees the zone no longer associated with VPC A and removes it from VPC A's resolver. app1 then gets
the public answer, or NXDOMAIN if no public zone has the name. In a real cloud an answer already cached
could linger for its TTL; the lab's resolver restarts with an empty cache.

```quiz
question: "In the labs, what makes a private zone answer only for the VPCs it is associated with?"
choices:
  - text: "A resolver node per VPC, to which cloudsync gives only the zones associated with that VPC"
    correct: true
    why: "cloudsync reads the zones and their associations from moto and configures each VPC's resolver with its own zones."
  - text: "moto refuses queries from other VPCs"
    why: "moto answers API calls only; it never sees a DNS query."
  - text: "A firewall rule on the VPC router drops DNS from VPC B"
    why: "VPC B still gets answers, just without the private zone, as in a real cloud."
```

Not modeled at all: permissions on zones and endpoints, sharing across accounts (RAM, Profiles), quotas
such as Part 7's packet limit, DNS Firewall, prices, endpoint services (Part 8), and the provider's resolver
running in every zone. Query logging is modeled by the resolvers' own logs (`/var/log/unbound-*.log`), which
the series reads in a step of its own.

## One construct, three names

| What it does | AWS | Azure | Google Cloud |
|---|---|---|---|
| built-in resolver | Route 53 VPC Resolver, base + 2 or `169.254.169.253` | Azure-provided DNS, `168.63.129.16` | metadata server `169.254.169.254`, Cloud DNS |
| zone only some networks see | private hosted zone, associated with VPCs | private DNS zone, virtual network links | private zone, authorized VPC networks |
| data center asks the cloud | Resolver inbound endpoint | DNS Private Resolver inbound endpoint | inbound server policy entry points |
| cloud asks the data center | outbound endpoint and forwarding rules | outbound endpoint and DNS forwarding ruleset | forwarding zone (or an outbound server policy) |
| choosing between matches | most specific rule or zone | longest suffix | longest matching suffix |
| one network uses another's names | associate the zone or share the rule | link the zone to the VNet | peering zone |
| a service at an address in your subnet | interface endpoint (PrivateLink) | private endpoint | Private Service Connect endpoint |
| a service reached by a route | gateway endpoint (S3, DynamoDB) | service endpoint | Private Google Access, per subnet |
| share names with other accounts | RAM-shared rules, cross-account zone association, Route 53 Profiles | one private DNS zone linked to hub and spoke VNets | cross-project binding: a private zone bound to a network in another project of the organization |
| offer your own service privately | endpoint service behind a Network Load Balancer | Private Link service behind a Standard Load Balancer | service attachment on a load balancer |

Read the rows as "solves the same problem", not "is the same thing".

## Summary

- Every cloud network already has a resolver run by the provider, at a special address that only the VMs inside that network can use.
- A private zone answers only for the networks it is tied to, and when a matching private zone lacks a name, AWS and Google Cloud answer NXDOMAIN instead of trying public DNS.
- An outbound endpoint and a forwarding rule send a domain and all its subdomains to your own servers; the most specific rule wins, and a system rule keeps a subdomain with the VPC resolver.
- Google Cloud forwards queries from a range shared by all its customers, so the data center needs a route for that range back to the VPC and a firewall opening for it.
- An inbound endpoint gives the data center an ordinary address to send queries to, and the VPC that holds the endpoint decides which zones answer.
- An interface endpoint puts a service at an address in your subnet and changes its name through DNS; a gateway endpoint changes only a route.
- Large estates keep rules, zones and endpoints in one place and share them; a spoke needs both the name and the route before it can use a shared endpoint.
- The resolver path has a fixed packet limit per network interface, query logs record unique lookups rather than every query, and DNS Firewall sees only what passes through the VPC resolver.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| VPC resolver | the recursive resolver the provider runs for every network | Concepts for this lesson |
| Private zone | a DNS zone answered only for the networks it is tied to | Part 2 |
| Split horizon | one name with a private answer inside your networks and a public one outside | Part 2 |
| Negative caching | keeping a "no such name" answer for a time set by the zone's start of authority record | Part 2 |
| Outbound endpoint | network interfaces in your subnets that forwarded queries leave from | Part 3 |
| Forwarding rule | a domain and the servers its queries go to, subdomains included | Part 3 |
| System rule | a rule that keeps a subdomain of a forwarded domain with the VPC resolver | Part 3 |
| Inbound endpoint | network interfaces with addresses in your subnets that take queries from outside the VPC | Part 4 |
| Interface endpoint | a network interface in your subnet, with an address from it, that leads to a service | Part 5 |
| Gateway endpoint | a route to a service's prefix list, for Amazon S3 and DynamoDB only | Part 5 |
| Route 53 Profile | a bundle of zones, rules and other DNS settings shared with many VPCs | Part 6 |
| Endpoint service | a provider's own service, behind a Network Load Balancer, offered through private endpoints | Part 8 |

## Check your understanding

1. A VM in an AWS VPC can't resolve a name in a private hosted zone you just created. What two things do
   you check first?

   <details class="deeper"><summary>Answer</summary>

   That the zone is associated with this VPC, and that the VPC has both `enableDnsSupport` and
   `enableDnsHostnames` set to true.

   </details>

2. Inside the VPC, `www.example.com` returns NXDOMAIN, but from home it works. What is the likely design,
   and the fix?

   <details class="deeper"><summary>Answer</summary>

   A private zone `example.com` is associated with the VPC and has no `www` record. Add the record, or turn
   on the zone's public DNS fallback.

   </details>

3. An on-premises server receives Google Cloud's forwarded queries but its replies never arrive. Where do
   you look?

   <details class="deeper"><summary>Answer</summary>

   At the data center's route to `35.199.192.0/19` (it must point back through the VPN tunnel or attachment
   of the VPC that sent the query) and at its firewall for TCP and UDP port 53 from that range.

   </details>

4. Why does an interface endpoint usually come with a private zone, and a gateway endpoint never?

   <details class="deeper"><summary>Answer</summary>

   The interface endpoint is a new address, so the service's name must be made to point at it. The gateway
   endpoint keeps the public addresses and changes only the route to them.

   </details>

## Where you'll see this

- `cloud-dns`: this module's labs, which build the VPC resolver, split horizon, forwarding both ways and
  private endpoints, then a troubleshooting lab.
- `basics-dns`: Unbound and NSD from the beginning, and `dig` to read their answers.
- `dnsmail-primer`: why a resolver's choice of whom to ask is a matter of trust.
- `platform-cloud-connect-hybrid-vpn`: the VPN every hybrid query in these labs rides.

## Reference

- [Amazon VPC User Guide, *Understanding Amazon DNS*](https://docs.aws.amazon.com/vpc/latest/userguide/AmazonDNS-concepts.html)
- [Route 53 Developer Guide, *What is Route 53 VPC Resolver?*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/resolver.html); [*Resolving DNS queries between VPCs and your network*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/resolver-overview-DSN-queries-to-vpc.html); [*Using rules to control which queries are forwarded*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/resolver-overview-forward-vpc-to-network-using-rules.html)
- [Route 53 Developer Guide, *Working with private hosted zones*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/hosted-zones-private.html); [*Considerations when working with a private hosted zone*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/hosted-zone-private-considerations.html)
- [AWS PrivateLink Guide, *Access AWS services through AWS PrivateLink*](https://docs.aws.amazon.com/vpc/latest/privatelink/privatelink-access-aws-services.html); [*Gateway endpoints*](https://docs.aws.amazon.com/vpc/latest/privatelink/gateway-endpoints.html)
- [Microsoft Learn, *Azure DNS Private Resolver overview*](https://learn.microsoft.com/en-us/azure/dns/dns-private-resolver-overview); [*What is IP address 168.63.129.16?*](https://learn.microsoft.com/en-us/azure/virtual-network/what-is-ip-address-168-63-129-16); [*Virtual network links*](https://learn.microsoft.com/en-us/azure/dns/private-dns-virtual-network-links)
- [Microsoft Learn, *Azure Private Endpoint private DNS zone values*](https://learn.microsoft.com/en-us/azure/private-link/private-endpoint-dns); [*Virtual network service endpoints*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-network-service-endpoints-overview)
- [Cloud DNS, *DNS zones overview*](https://docs.cloud.google.com/dns/docs/zones/zones-overview); [*Forwarding zones*](https://docs.cloud.google.com/dns/docs/zones/forwarding-zones); [*DNS server policies*](https://docs.cloud.google.com/dns/docs/server-policies-overview)
- [Google Cloud, *Private Service Connect*](https://docs.cloud.google.com/vpc/docs/private-service-connect); [*Private Google Access*](https://docs.cloud.google.com/vpc/docs/private-google-access)
- [Route 53 Developer Guide, *Managing forwarding rules*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/resolver-rules-managing.html): sharing rules with AWS RAM, what the account a rule is shared with can do (Part 6)
- [Route 53 Developer Guide, *Associating an Amazon VPC and a private hosted zone that you created with different AWS accounts*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/hosted-zone-private-associate-vpcs-different-accounts.html): authorize, associate, delete the authorization (Part 6)
- [Terraform AWS provider, *aws_route53_vpc_association_authorization*](https://github.com/hashicorp/terraform-provider-aws/blob/main/website/docs/r/route53_vpc_association_authorization.html.markdown) (Part 6)
- [Route 53 Developer Guide, *What are Amazon Route 53 Profiles?*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/profiles.html): what a Profile holds, two per VPC, priorities, which setting wins (Part 6)
- [AWS whitepaper, *Building a Scalable and Secure Multi-VPC AWS Network Infrastructure*, "Centralized access to VPC private endpoints"](https://docs.aws.amazon.com/whitepapers/latest/building-scalable-secure-multi-vpc-network-infrastructure/centralized-access-to-vpc-private-endpoints.html): private DNS off, a zone of your own associated with the spokes (Part 6)
- [Microsoft Learn, *Azure Private Endpoint DNS integration scenarios*](https://learn.microsoft.com/en-us/azure/private-link/private-endpoint-dns-integration): one zone linked to hub and spokes, forwarding the public zone name to the Private Resolver (Part 6)
- [Microsoft Learn, *Azure Virtual Network Name Resolution Guide*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-networks-name-resolution-for-vms-and-role-instances): public and internal name resolution, per-VM throttling, own DNS servers forwarding to 168.63.129.16 (Parts 1, 6, 7)
- [Amazon EC2 User Guide, *Monitor network performance for ENA settings on your EC2 instance*](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/monitoring-network-performance-ena.html): the link-local maximum per network interface, `linklocal_allowance_exceeded` (Part 7)
- [Route 53 Developer Guide, *Resolver query logging*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/resolver-query-logs.html) and [*Using DNS Firewall to filter outbound DNS traffic*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/resolver-dns-firewall.html) (Part 7)
- [AWS PrivateLink Guide, *Share your services through AWS PrivateLink*](https://docs.aws.amazon.com/vpc/latest/privatelink/privatelink-share-your-services.html) and [*Configure an endpoint service*](https://docs.aws.amazon.com/vpc/latest/privatelink/configure-endpoint-service.html) (Part 8)
- [Microsoft Learn, *What is Azure Private Link service?*](https://learn.microsoft.com/en-us/azure/private-link/private-link-service-overview) (Part 8)
- [Cloud DNS, *Cross-project binding zones*](https://docs.cloud.google.com/dns/docs/zones/cross-project-binding) (comparison table)
- [Google Cloud, *About published services*](https://docs.cloud.google.com/vpc/docs/about-vpc-hosted-services) and [*Manage security for Private Service Connect producers*](https://docs.cloud.google.com/vpc/docs/manage-security-private-service-connect-producers) (Part 8)
- [Unbound, *unbound.conf(5)*](https://unbound.docs.nlnetlabs.nl/en/latest/manpages/unbound.conf.html) and [*unbound-control(8)*](https://unbound.docs.nlnetlabs.nl/en/latest/manpages/unbound-control.html); [NSD documentation](https://nsd.docs.nlnetlabs.nl/en/latest/)
- moto coverage: [Route 53](https://docs.getmoto.org/en/latest/docs/services/route53.html), [Route 53 Resolver](https://docs.getmoto.org/en/latest/docs/services/route53resolver.html), [EC2](https://docs.getmoto.org/en/latest/docs/services/ec2.html)
- [Jeff Barr, *Amazon Route 53 – The AWS Domain Name Service*, AWS News Blog, December 5, 2010](https://aws.amazon.com/blogs/aws/amazon-route-53-the-aws-domain-name-service/): the launch, "a programmable Domain Name Service" (Introduction)
- [*Amazon Route 53 features*, aws.amazon.com](https://aws.amazon.com/route53/features/): the name comes from port 53 (Introduction)
- [Shaun Ray, *New – Amazon Route 53 Resolver for Hybrid Clouds*, AWS News Blog, November 19, 2018](https://aws.amazon.com/blogs/aws/new-amazon-route-53-resolver-for-hybrid-clouds/): the ".2 resolver" named Route 53 Resolver, endpoints and conditional forwarding rules, building DNS servers and forwarders before, sharing rules with RAM, launch pricing (Part 3, Introduction)
- [RFC 3927, *Dynamic Configuration of IPv4 Link-Local Addresses*, S. Cheshire, B. Aboba, E. Guttman, May 2005](https://www.rfc-editor.org/rfc/rfc3927.html): 169.254/16, §2.7 link-local packets are not forwarded (Part 1, Introduction)
- [RFC 9499, *DNS Terminology*, P. Hoffman, K. Fujiwara, March 2024](https://www.rfc-editor.org/rfc/rfc9499.html): §6 "Split DNS", views, "Forwarding" (Parts 2 and 3, Introduction)
- [RFC 1035, *Domain Names – Implementation and Specification*, P. Mockapetris, November 1987](https://www.rfc-editor.org/rfc/rfc1035.html): §4.1.1 Name Error and Recursion Desired, §4.2.1 the 512-byte UDP limit and truncation (Parts 2 and 3)
- [RFC 2308, *Negative Caching of DNS Queries (DNS NCACHE)*, M. Andrews, March 1998](https://www.rfc-editor.org/rfc/rfc2308.html): Abstract why negative caching, §5 the negative answer's TTL (Part 2, Introduction)
- [RFC 7766, *DNS Transport over TCP – Implementation Requirements*, J. Dickinson, S. Dickinson, R. Bellis, A. Mankin, D. Wessels, March 2016](https://www.rfc-editor.org/rfc/rfc7766.html): §1 TCP required, larger responses (Part 3, Introduction)
- [Sergio Figueiredo, *Announcing Azure DNS Private Resolver: Now in preview*, Azure Blog, May 17, 2022](https://azure.microsoft.com/en-us/blog/announcing-azure-dns-private-resolver-now-in-preview/) and [*Announcing Azure DNS Private Resolver general availability*, October 18, 2022](https://azure.microsoft.com/en-us/blog/announcing-azure-dns-private-resolver-general-availability/): dates, no virtual machine-based DNS servers (Introduction)
- [Jeff Barr, *New – VPC Endpoint for Amazon S3*, AWS News Blog, May 11, 2015](https://aws.amazon.com/blogs/aws/new-vpc-endpoint-for-amazon-s3/): internet gateway and NAT instances before, names unchanged, routing changed (Part 5, Introduction)
- [Colm MacCárthaigh (guest post), *New – AWS PrivateLink for AWS Services*, AWS News Blog, November 8, 2017](https://aws.amazon.com/blogs/aws/new-aws-privatelink-endpoints-kinesis-ec2-systems-manager-and-elb-apis-in-your-vpc/): the "virtual cable" outside the VPC against interfaces inside it, security groups, Direct Connect, private DNS override (Part 5, Introduction)
- [Martin Beeby, *Log your VPC DNS queries with Route 53 Resolver Query Logs*, AWS News Blog, August 27, 2020](https://aws.amazon.com/blogs/aws/log-your-vpc-dns-queries-with-route-53-resolver-query-logs/): why customers wanted query logs (Part 7)
- [P. Vixie, V. Schryver, *DNS Response Policy Zones (RPZ)*, draft-vixie-dnsop-dns-rpz-00, June 2018](https://datatracker.ietf.org/doc/html/draft-vixie-dnsop-dns-rpz-00): Abstract, §10 designed in 2009, first BIND patch (Part 7)
- [AWS What's New, *Introducing Amazon Route 53 Resolver DNS Firewall*, March 31, 2021](https://aws.amazon.com/about-aws/whats-new/2021/03/introducing-amazon-route-53-resolver-dns-firewall/): the customers' request, exfiltration (Part 7)
- [W. Tarreau, *The PROXY protocol, Versions 1 & 2*, HAProxy Technologies](https://www.haproxy.org/download/1.8/doc/proxy-protocol.txt): revision history, §1 the problem, §2 the receiver must be configured for it (Part 8)
- [NLnet Labs, *History*](https://nlnetlabs.nl/history/) and [*About NSD*](https://nlnetlabs.nl/projects/nsd/about/): NSD's start in 2001 for the root servers, Unbound in 2007, NSD authoritative only (Part 9)
