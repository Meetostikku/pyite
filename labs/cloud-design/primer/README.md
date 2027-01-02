# Designing a cloud network: from one VPC to many

## Introduction

**What it is.** A first cloud network is one Virtual Private Cloud (VPC), one region, a few subnets. A real one, a
year later, is dozens of VPCs: one per team and environment, in two or three regions, joined to each other and to
a data center. Designing a cloud network means planning that growth: which accounts hold which networks, where
they run, which addresses they get, and who may change them.

**The problem it solves.** Almost every
decision in that growth can be changed later at some cost. One can't: the address ranges you gave each VPC and
subnet. Two networks with the same range can't be joined by peering, and a VPC's first range can never be
removed or resized. So the design work of a cloud network starts with a plan on paper, before the first
`tofu apply`.

**Where it came from: zones.** Amazon Web Services (AWS) announced availability zones for its virtual machine service, Amazon Elastic Compute Cloud (EC2), on March 26, 2008, and listed them among the top requests of EC2 developers ([AWS, 2008](https://aws.amazon.com/about-aws/whats-new/2008/03/26/announcing-elastic-ip-addresses-and-availability-zones-for-amazon-ec2/)). Jeff Barr's post gave the reasoning: a zone is designed to be insulated from failures in the region's other zones, so an application running in several is protected from the loss of one ([Barr, 2008](https://aws.amazon.com/blogs/aws/new-ec2-feature/)).

Azure's zones became generally available on March 30, 2018, at first in selected regions of the United States and Europe ([Microsoft, 2018](https://azure.microsoft.com/en-us/blog/azure-availability-zones-now-available-for-the-most-comprehensive-resiliency-strategy/)).

**Where it came from: private ranges.** The three blocks of private Internet Protocol (IP) addresses were set aside in Request for Comments (RFC) 1918, published in February 1996 by Y. Rekhter of Cisco Systems, B. Moskowitz of Chrysler, D. Karrenberg and G. J. de Groot of the Réseaux IP Européens (RIPE) Network Coordination Centre (NCC), and E. Lear of Silicon Graphics. Two worries drove it: running out of globally unique addresses and, "far more pressing", routing overhead growing past what Internet providers could handle ([RFC 1918 §2](https://www.rfc-editor.org/rfc/rfc1918.html#section-2)).

**Where it came from: many accounts.** AWS Organizations became generally available on February 27, 2017, with service control policies, to manage policies across many accounts without custom scripts and manual processes ([AWS, 2017](https://aws.amazon.com/about-aws/whats-new/2017/02/aws-organizations-now-generally-available/)). AWS Control Tower, which sets up a landing zone automatically, followed on June 24, 2019 ([AWS, 2019](https://aws.amazon.com/about-aws/whats-new/2019/06/aws-control-tower-is-now-generally-available/)).

Sharing one network between accounts answered a different complaint. Until late 2018 every AWS account needed VPCs of its own, and some customers had hundreds or thousands to connect; they asked for central control and for ways to save IPv4 addresses ([Vaganov, 2019](https://aws.amazon.com/blogs/networking-and-content-delivery/vpc-sharing-a-new-approach-to-multiple-accounts-and-vpc-management/)). Google Cloud had made its Shared VPC generally available in June 2017, so a central team could run the network while developers kept their own projects, billing and quotas ([Pattan, 2017](https://cloud.google.com/blog/products/gcp/getting-started-with-shared-vpc)).

**Where it's used today.** All three clouds in this module document designs of this kind for their customers:
AWS a whitepaper on organizing an environment into multiple accounts ([AWS, *Benefits of using multiple AWS
accounts*](https://docs.aws.amazon.com/whitepapers/latest/organizing-your-aws-environment/benefits-of-using-multiple-aws-accounts.html)),
Microsoft its platform and workload landing zones ([Microsoft Learn, *What is an Azure landing
zone?*](https://learn.microsoft.com/en-us/azure/cloud-adoption-framework/ready/landing-zone/)), and Google Cloud
its Shared VPC of host and service projects ([Google Cloud, *Shared VPC*](https://docs.cloud.google.com/vpc/docs/shared-vpc)).

**Where this lesson fits.** This is the first lesson of the cloud design module, in the Cloud area after
`cloud-foundations`, which built one VPC by hand. It is a reading: it covers the plan, then follows one route from
OpenTofu code to a Linux command on a lab node. `reading-under-the-hood` comes next and looks at the hosts under a
VPC. Then the `zones` series puts the plan into code: `address-plan`, `availability-zones`, `ipv6-dual-stack`,
`overlapping-ranges` and `overlay-hosts`, and `troubleshooting` closes the module.

## Before you start

- `cloud-foundations`: a VPC on AWS. You have built its route tables,
  gateways, security groups and network access control lists (ACLs) by hand in Linux, and joined VPCs with peering
  and a transit gateway.
- `platform-cloud-primer`: how the labs from here on use OpenTofu against a mock of the AWS application programming
  interface (API).
- `auto-opentofu`: plan, apply, state and modules.
- Subnetting from `basics`: prefix lengths, and how many addresses a `/24` holds. Every page uses it.

The last lab of this module, `overlay-hosts`, also needs `dc-evpn-vxlan-l2`: it spreads one VPC over two hosts
with Virtual Extensible LAN (VXLAN) and Ethernet VPN (EVPN).

## The big picture

This reading covers the plan from the Introduction: accounts and environments, regions and availability zones, the address plan,
the addresses each cloud keeps for itself and the quotas that cap a design, what each path of traffic costs, and
who owns the network when many accounts share it. Then it follows one route from your OpenTofu code to a Linux
command on a lab node, so you know exactly what the labs of this module do when you apply.

```show
title: "One VPC grows into many"
text: "Simulated: a year of growth, and the one decision that can't be redone."
simplifies: "Accounts, regions and zones are left out; the transit gateway stands for whatever joins the networks."
stage:
  nodes:
    dc: {at: [80, 160], kind: server, label: "data center 10.0.0.0/12"}
    tgw: {at: [420, 160], kind: router, label: "transit gateway"}
    prod: {at: [760, 40], kind: cloud, label: "vpc-prod 10.32.0.0/16"}
    stg: {at: [760, 160], kind: cloud, label: "vpc-staging 10.33.0.0/16"}
    new: {at: [760, 280], kind: cloud, label: "vpc-new 10.0.0.0/16"}
  links: [dc-tgw, tgw-prod, tgw-stg, tgw-new]
start:
  links: {tgw:stg: down, tgw:new: down}
tables:
  "transit gateway routes":
    columns: [destination, to]
    rows:
      - ["10.0.0.0/12", "data center"]
      - ["10.32.0.0/16", "vpc-prod"]
simulate:
  - caption: "Year one: one VPC, vpc-prod, with a range from the plan that the data center doesn't use. The transit gateway routes between them."
    send: [{path: [prod, tgw, dc], label: "to 10.1.2.3", color: "#e8590c"}]
  - caption: "A second team gets vpc-staging, 10.33.0.0/16, the next block of the plan. One more route, nothing else changes."
    links: {tgw:stg: up}
    tables: {"transit gateway routes": {set: [["10.33.0.0/16", "vpc-staging"]]}}
  - caption: "A third team built vpc-new from a tutorial, with 10.0.0.0/16. That range lies inside the data center's 10.0.0.0/12."
    links: {tgw:new: up}
    ports: {tgw:new: {text: "overlaps dc", tone: bad}}
  - caption: "A packet from vpc-prod to 10.0.1.5 matches both. The longer prefix wins, so it goes to vpc-new, though the data center also has a 10.0.1.5."
    send: [{path: [prod, tgw, new], label: "to 10.0.1.5", color: "#c92a2a"}]
    tables: {"transit gateway routes": {set: [["10.0.0.0/16", "vpc-new"]]}}
  - caption: "In the end, a route, a gateway or a whole VPC can be rebuilt in an afternoon. The overlapping range can only be renumbered, which is why the plan comes first."
```

## Concepts for this lesson

- **Account.** The container that owns cloud resources, pays for them and holds their permissions: an AWS
  account, an Azure subscription, a Google Cloud project. Organizations use many of them.
- **Environment.** One copy of a system for one purpose: production (prod), staging, development (dev). Each
  usually gets its own VPC, and often its own account.
- **Region.** A separate geographic area of a provider, such as `us-east-2`. Each region is designed to be
  isolated from the others.
- **Availability zone.** An isolated location inside a region, with its own power and networking. A
  zone failing should leave the other zones of its region running.
- **Address plan.** The written list of which range goes to which region, environment, VPC and subnet,
  including the ranges kept spare for growth.
- **Overlap.** Two ranges that share at least one address, such as `10.0.0.0/16` and `10.0.4.0/22`. A router
  can't tell which of two networks an overlapping address belongs to.
- **Reserved address.** An address in a subnet that the provider keeps for its own use, so no virtual machine (VM) can have it.
- **Quota.** A cap on how many of something one account, subscription or project may create, such as five
  VPCs per region. Many can be raised on request; some are fixed.
- **Data transfer charge.** A price per gigabyte for traffic that crosses a boundary the provider meters:
  between zones, between regions, out to the internet.
- **Landing zone.** The multi-account setup a company prepares before teams arrive: the account structure, a
  central network, and the guardrails every account inherits.
- **Reconciler.** A program that compares what is stored (desired state) with what exists (actual state) and
  applies only the difference, over and over. In these labs it is `cloudsync`.

## Part 1 — Accounts and environments

**Why.** Picture one AWS account holding everything: the production database, a developer's experiment and the
test copy of the website. One wrong permission or one deleted route table can reach all three. A team that
shares the account also shares its quotas, so a test that creates hundreds of objects can stop production from
creating one more (Part 4 lists the quotas that shape a network design).

**What it buys us, and why this design.** You might ask why teams do not simply create separate VPCs inside one account and rely on AWS Identity and Access Management (IAM) policies to keep engineers apart.

AWS describes separate accounts as a way to restrict permissions at the coarse-grained account level rather than managing fine-grained access within one broad account, and it allocates quotas and API request rate limits per account.

The
trade-off is operational overhead: you now manage multiple bills, cross-account roles and inter-account network
links, which is why Part 6 introduces organizations and landing zones to govern many accounts at once.

**How.** AWS's guidance on multiple accounts gives the reasons to split (AWS whitepaper, *Benefits of using
multiple AWS accounts*):

| Reason | What a separate account gives you |
|---|---|
| distinct security controls per environment | prod and non-prod resources and data are separated by default |
| limit the impact of a mistake | a misconfiguration in one account is contained and doesn't reach workloads in others |
| quotas and API request rates | they are allocated per account, so one workload can't use up another's (Part 4) |
| costs | an account is the default unit AWS allocates costs to (Part 5: what network traffic costs) |

For the network this means one VPC per environment at least, usually in its own account, joined on purpose
(peering, a transit gateway) only where traffic must flow; Part 6 shows how a landing zone decides who builds
and owns those links.

The other two clouds have the same idea under other names:

| What it is | AWS | Azure | Google Cloud |
|---|---|---|---|
| the unit that owns resources and bills | account | subscription (a virtual network is dedicated to one) | project (a project can hold several VPC networks) |
| a group of those units | organization, organizational units | management groups | organization, folders |
| how a network reaches another unit | peering, transit gateway, sharing a VPC | virtual network peering | VPC Network Peering, Shared VPC |

```show
title: "Two environments, two accounts"
text: "Simulated: a change meant for dev, and what it can and can't reach when prod lives in another account."
simplifies: "Each account holds one VPC and one route table; the permissions that keep the accounts apart are one step."
stage:
  nodes:
    eng: {at: [80, 160], icon: "👤", label: "engineer"}
    dev: {at: [420, 60], kind: cloud, label: "account dev"}
    prod: {at: [420, 260], kind: cloud, label: "account prod"}
    devvpc: {at: [760, 60], kind: router, label: "vpc-dev 10.34.0.0/16"}
    prodvpc: {at: [760, 260], kind: router, label: "vpc-prod 10.32.0.0/16"}
  links: [eng-dev, eng-prod, dev-devvpc, prod-prodvpc]
tables:
  "what changed":
    columns: [account, result]
    rows: []
simulate:
  - caption: "The engineer, signed in to the dev account, deletes a default route in vpc-dev's route table. The dev account allows it; dev's private subnets lose their way out."
    send: [{path: [eng, dev, devvpc], label: "DeleteRoute", color: "#1c7ed6"}]
    tables: {"what changed": {set: [["dev", "route deleted"]]}}
  - caption: "The same call aimed at prod is a call to a different account, with its own permissions. The engineer's dev permissions don't reach it."
    send: [{from: eng, to: prod, label: "DeleteRoute", color: "#c92a2a", drop: "not allowed here"}]
    tables: {"what changed": {set: [["prod", "nothing"]]}}
  - caption: "In the end the mistake stayed inside dev. Had both VPCs lived in one account, the same permission would have reached both."
```

**Predict.** If dev and prod each get their own VPC but both VPCs use `10.0.0.0/16`, what happens the day the
two teams need to reach a shared service in a third VPC?

<details class="deeper"><summary>Answer</summary>

The shared VPC can't be peered with both: AWS refuses a peering between VPCs with matching or overlapping
ranges, and the shared VPC's route table couldn't hold two different routes for the same `10.0.0.0/16` anyway.
Separate accounts don't remove the need for separate address ranges. Part 3 is about exactly that.

</details>

```quiz
question: "Why does AWS's guidance put prod and dev in separate accounts rather than separate VPCs in one account?"
choices:
  - text: "An account is a boundary for permissions, quotas and costs, so a mistake or a runaway test in dev stays in dev"
    correct: true
    why: "Two VPCs in one account still share that account's permissions and quotas; a separate account separates them by default."
  - text: "Two VPCs in one account can't have different address ranges"
    why: "They can, and should. The address range is set per VPC, whatever account it is in."
  - text: "VPCs in different accounts can never be connected"
    why: "They can: peering and transit gateways work across accounts. The split is about control, not about cutting the network."
```

## Part 2 — Regions and availability zones

**Why.** A data center can lose power, cooling or its network. If every VM of a service runs in one place, the
service stops with it. Providers group data centers so you can place copies of a service in places that fail
independently, and the network design has to follow that grouping.

**What it buys us, and why this design.** AWS's stated reason for zones is that failures such as fire or flooding affect only one zone, and it recommends deploying across several. AWS says each Region is designed to be isolated from the other Regions.

Each Availability Zone is one or more data centers with redundant power, networking and connectivity in separate facilities, and the zones in a Region are linked by low-latency, high-bandwidth, highly redundant networking over dedicated metro fiber.

**How.** AWS describes two levels ([AWS, *Regions and Availability Zones*](https://docs.aws.amazon.com/global-infrastructure/latest/regions/aws-regions-availability-zones.html)):

- A **region** is a separate geographic area, designed to be isolated from other regions. Most resources are
  regional: you see them only in the region you created them in.
- An **availability zone** is one or more discrete data centers with redundant power, networking and
  connectivity, in separate facilities. The zones of a region are joined by low-latency, redundant networking.
  Each AWS region has at least three.

The network detail that matters most: **an AWS subnet lives entirely in one availability zone** and can't
span zones ([AWS, *Subnets for your VPC*](https://docs.aws.amazon.com/vpc/latest/userguide/configure-subnets.html)). A VPC spans the region; its subnets don't.

To survive a zone failure
you need at least one subnet in each of two zones, with VMs in both, and the address plan needs a range for
each zone.

The other clouds draw the line elsewhere:

| | AWS | Azure | Google Cloud |
|---|---|---|---|
| virtual network | regional VPC | regional VNet, which spans the region's zones | global VPC network |
| subnet | in one availability zone | regional | regional |
| what is zonal | the subnet, and the VMs in it | VMs and other zonal resources you place in a zone | VM instances and disks |
| zone names | `us-east-2a`; a zone ID (AWS's `AZ ID`) such as `use2-az1` names the same place in every account | logical zones 1, 2, 3, mapped to physical zones per subscription | zones such as `us-central1-a` |

Two consequences for design:

- **Zone names can differ between accounts.** In AWS's oldest regions, for accounts created before November
  2025, `us-east-1a` in your account may be a different place than `us-east-1a` in another; the zone ID is the
  same place everywhere ([AWS, *AWS Availability Zones*](https://docs.aws.amazon.com/global-infrastructure/latest/regions/aws-availability-zones.html)). Azure maps its logical zone numbers to physical zones
  per subscription in the same way. When two accounts must line up zone by zone, compare zone IDs, not names.
- **Azure and Google Cloud subnets don't pin you to a zone.** They can span zones: you still spread VMs over zones, but one subnet can
  hold all of them. In AWS each zone needs its own subnet, so an AWS plan has a subnet per zone per tier. (A tier is a layer of subnets with one job; the plan in Part 3 has two, private and public.)

<details class="deeper"><summary>Going deeper: why AWS independently mapped zone names across accounts</summary>

If every customer's account mapped zone a to the same physical building, human habit would pile most single-zone
workloads into that first listed zone, overloading one facility while zones b and c sat underused. In older Regions, AWS says the independent mapping kept resources spread across zones even when most customers chose the first zone.

The consequence in a multi-account company is subtle: if Account A shares a subnet or peers with Account B and
both teams pick "zone a" hoping to keep traffic local and avoid cross-zone transfer charges, they may land in
different buildings.

Comparing the zone ID, which AWS says is the same physical location in every account, is how you coordinate zones across accounts.

AWS uses a uniform mapping of zone names to zone IDs in all Regions introduced after November 2012. In nine older Regions, including US East (N. Virginia), US West (Oregon) and Europe (Ireland), accounts created before November 2025 have an independent mapping and accounts created starting November 2025 get the same mapping ([AWS, *AZ IDs*](https://docs.aws.amazon.com/global-infrastructure/latest/regions/az-ids.html)).

</details>

```show
title: "A zone fails; its subnet goes with it"
text: "Simulated: one AWS VPC with a private subnet in each of two zones and a web server in each. Zone a fails."
simplifies: "One VPC router stands for the provider's network in both zones, and the load balancer's health checks are one step."
stage:
  nodes:
    user: {at: [80, 160], icon: "👤", label: "client"}
    lb: {at: [330, 160], kind: router, label: "load balancer"}
    weba: {at: [640, 60], kind: host, label: "web-a 10.32.0.10"}
    webb: {at: [640, 260], kind: host, label: "web-b 10.32.16.10"}
  links: [user-lb, lb-weba, lb-webb]
start:
  ports: {weba:lb: {text: "zone a", tone: info}, webb:lb: {text: "zone b", tone: info}}
tables:
  "subnets":
    columns: [subnet, zone, state]
    rows:
      - ["10.32.0.0/20", "a", "up"]
      - ["10.32.16.0/20", "b", "up"]
simulate:
  - caption: "Requests are spread over web-a in zone a's subnet and web-b in zone b's subnet."
    send: [{path: [user, lb, weba], label: "request", color: "#e8590c"}, {path: [user, lb, webb], label: "request", color: "#e8590c", at: 0.8}]
  - caption: "Zone a fails. Its subnet 10.32.0.0/20 lives only in zone a, so web-a and the whole subnet are gone."
    links: {weba:lb: down}
    ports: {weba:lb: {text: "zone a down", tone: bad}}
    tables: {"subnets": {set: [["10.32.0.0/20", "a", "down"]]}}
  - caption: "The load balancer's health checks to web-a fail, and it stops sending requests there."
    send: [{from: lb, to: weba, label: "health check", color: "#c92a2a", drop: "no answer"}]
  - caption: "Every request now goes to web-b in zone b. The service stayed up because the plan gave zone b a subnet of its own."
    send: [{path: [user, lb, webb], label: "request", color: "#e8590c"}]
```

**Predict.** Your AWS VPC has subnets in zones a and b. A third zone, c, is needed. Can you stretch the zone a
subnet into zone c, or what do you do instead?

<details class="deeper"><summary>Answer</summary>

You can't stretch it: a subnet lives in one zone. You create a new subnet in zone c, with a range of its own
from the VPC's range. If the plan left no free range in the VPC, you have to add a secondary range first (Part
3), which is why a good plan reserves a range for a zone you don't use yet.

</details>

```quiz
question: "In an AWS VPC, why does a service that must survive a zone failure need at least two subnets?"
choices:
  - text: "Each AWS subnet lives in exactly one availability zone, so VMs in two zones need a subnet in each"
    correct: true
    why: "The VPC spans the region, but each subnet is pinned to one zone; a second zone means a second subnet."
  - text: "Each subnet can hold only one VM per zone"
    why: "A subnet holds as many VMs as it has free addresses; the limit is the zone, not the count."
  - text: "Load balancers only accept targets in different subnets"
    why: "The reason is the zone a subnet lives in. In Azure or Google Cloud one regional subnet can hold VMs in several zones."
```

## Part 3 — The address plan, and why it is the hardest thing to change

**Why.** A route table, a security group or a whole VPC can be replaced in an afternoon. An address range can't,
because it is copied into everything that talks to it: every route table in every VPC that reaches it, every
firewall rule that names it, the data center's routers and virtual private network (VPN) configurations, Domain Name System (DNS) records, application
settings. Worse, the clouds refuse to join networks whose ranges collide.

**What it buys us, and why this design.** Private IPv4 space defined by RFC 1918 is finite—three blocks in all:
10.0.0.0/8, 172.16.0.0/12 and 192.168.0.0/16—and AWS's own examples use 10.0.0.0/16, so overlap is easy.

Planning from the top down with contiguous, power-of-two blocks buys two things
at once: zero overlaps as teams multiply, and route summarization (one short prefix that stands for many longer ones). When Region 1 holds 10.32.0.0/13, your
data center routers need only one summary route for the whole region instead of dozens of individual VPC routes
that burn through Border Gateway Protocol (BGP) and route-table quotas.

The trade-off is sizing tension: carve
VPCs too small and container workloads or load balancers exhaust them; carve them too large and a growing
enterprise runs out of private space.

**Overlap is expected.** RFC 1918's reasoning was that many company hosts never needed to be reached from outside, so they could reuse addresses that are unique only inside the company ([RFC 1918 §2](https://www.rfc-editor.org/rfc/rfc1918.html#section-2)). Overlap between companies is therefore part of the design, not an accident.

**Consequences.** When teams skip the plan and launch overlapping ranges, the failure rarely shows up on day
one—it hits months later during a merger or when a shared-services VPC needs to reach both networks.

On a transit gateway, traffic follows the most specific matching route, so an overlapping, more specific VPC range attached next to a broader data center summary takes the traffic for that range.

<details class="deeper"><summary>Going deeper: RFC 6598 shared space as a pressure valve</summary>

When an enterprise's RFC 1918 space is already tight, AWS allows associating secondary IPv4 Classless
Inter-Domain Routing (CIDR) blocks from 100.64.0.0/10 (RFC 6598, originally reserved for Carrier-Grade Network
Address Translation) in sizes from /16 to /28 ([AWS, *VPC CIDR blocks*](https://docs.aws.amazon.com/vpc/latest/userguide/vpc-cidr-blocks.html)). RFC 6598 reserves 100.64.0.0/10 as Shared Address Space for Carrier-Grade NAT, and AWS lets you associate blocks from it with a VPC.

The block dates from April 2012. Its authors worked at Time Warner Cable, Rogers Communications, CableLabs, Telstra and Frontier Communications. IPv4 space was nearly exhausted, so Internet providers planned to deploy Carrier-Grade NAT devices, and the private address space then available caused operational problems there; they asked for a separate block of that size ([RFC 6598 §1](https://www.rfc-editor.org/rfc/rfc6598.html#section-1)).

</details>

**How.** What each provider documents about overlap and changing ranges:

| Rule | Source |
|---|---|
| AWS refuses a peering between VPCs with matching or overlapping IPv4 or IPv6 ranges, even if you only meant to use the parts that don't overlap | AWS, *How VPC peering connections work* |
| VPCs joined through one gateway of Direct Connect, AWS's private circuit service, must not overlap | AWS, *VPC CIDR blocks* |
| an AWS VPC range can't grow or shrink; you can add secondary ranges, but never remove the range the VPC was created with | AWS, *VPC CIDR blocks* |
| Azure can't peer virtual networks whose address spaces overlap | Microsoft Learn, *Azure Virtual Network* frequently asked questions |
| Google Cloud blocks subnet ranges that overlap ranges in peered networks; a subnet's primary range can be expanded but not replaced or shrunk | Google Cloud, *Subnets* |
| two Google Cloud auto mode networks always overlap (all use `10.128.0.0/9`), so Google recommends custom mode in production | Google Cloud, *VPC networks* |

So the plan is written once, up front, from the top down: one block for all cloud networks that overlaps
nothing in the data center, cut into a block per region, then a VPC per environment, then subnets per zone and
tier, with spare blocks kept at each level. Here is one such plan, as an example (these ranges are ours, not a
provider's):

```mermaid
flowchart TD
  A["cloud: 10.32.0.0/12<br/>(data center keeps 10.0.0.0/12)"] --> B["region 1: 10.32.0.0/13"]
  A --> C["region 2: 10.40.0.0/13"]
  B --> D["prod VPC 10.32.0.0/16"]
  B --> E["staging 10.33.0.0/16"]
  B --> F["dev 10.34.0.0/16"]
  B --> G["spare 10.35–39"]
  D --> H["zone a private 10.32.0.0/20"]
  D --> I["zone b private 10.32.16.0/20"]
  D --> J["zone c, spare 10.32.32.0/20"]
  D --> K["public /24s 10.32.240–242"]
```

How to read it:

- **`10.32.0.0/12`** is 16 blocks of `/16`, `10.32` to `10.47`. Nothing in the data center uses them.
- **Each region gets a `/13`**, eight `/16`s: three environments now and five spare for new teams. Region 2
  repeats the pattern from `10.40`, so the second octet alone tells you the region and environment.
- **Each VPC is a `/16`**, the largest range AWS allows for a VPC. Inside it, every zone gets a `/20` for private
  subnets (4096 addresses) and a `/24` for public ones, and zone c is planned before it exists.
- **The plan is a document.** In `cloud-design-zones-address-plan` you write it as an OpenTofu module whose
  checks refuse an overlap before anything is applied.

```show
title: "An overlap found late"
text: "Simulated: two teams each built a VPC with 10.0.0.0/16 before there was a plan. Now a shared-services VPC must reach both."
simplifies: "Peering requests are one step each; the route table shows only the routes this story needs."
stage:
  nodes:
    shared: {at: [460, 60], kind: router, label: "vpc-shared 10.48.0.0/16"}
    a: {at: [160, 260], kind: router, label: "vpc-a 10.0.0.0/16"}
    b: {at: [760, 260], kind: router, label: "vpc-b 10.0.0.0/16"}
  links: [shared-a, shared-b]
tables:
  "vpc-shared route table":
    columns: [destination, target]
    rows:
      - ["10.48.0.0/16", "local"]
simulate:
  - caption: "vpc-shared peers with vpc-a. The ranges don't overlap, so the peering becomes active, and vpc-shared gets a route to vpc-a."
    send: [{from: shared, to: a, label: "peering request", color: "#1c7ed6"}]
    tables: {"vpc-shared route table": {set: [["10.0.0.0/16", "pcx to vpc-a"]]}}
  - caption: "vpc-shared asks to peer with vpc-b too. vpc-b's range is the same 10.0.0.0/16, and AWS refuses a peering between overlapping ranges."
    send: [{from: shared, to: b, label: "peering request", color: "#c92a2a", drop: "ranges overlap"}]
  - caption: "Even if it were allowed, the table can hold one route for 10.0.0.0/16: a reply to 10.0.1.5 could go to only one of the two VPCs."
  - caption: "In the end vpc-b can only be reached by renumbering it, or through address translation (a private NAT gateway, a later lab). A plan made first would have cost nothing."
```

**Predict.** Your prod VPC is `10.32.0.0/16` and its zones a and b already use `10.32.0.0/20` and
`10.32.16.0/20`. A team asks for a `/19` subnet in zone a. Where in the plan can it go, and what would you have
done differently if you'd known on day one?

<details class="deeper"><summary>Answer</summary>

A `/19` must start on a multiple of 32 in the third octet: `10.32.32.0/19` covers `10.32.32` to `10.32.63`, which
includes the `/20` kept for zone c, so it fits only if zone c's range moves to another free block. On day one
you'd have sized per-zone blocks for the largest subnet you expect, or kept a whole spare `/19` per zone.

</details>

```quiz
question: "AWS lets you add secondary ranges to a VPC later. Why is the first address plan still the hardest thing to change?"
choices:
  - text: "The VPC's first range can't be removed or resized, and every peer, route and rule that names a range must change with it"
    correct: true
    why: "Adding a range helps a VPC grow, but an overlap with another network or a range copied into every route table stays."
  - text: "Changing a range is fine, but OpenTofu can't plan it"
    why: "OpenTofu plans it; for a VPC's first range the plan is a replacement of the VPC and everything in it."
  - text: "Address ranges are fixed by the region you pick"
    why: "You choose the ranges. The provider only sets which sizes and blocks are allowed."
```

## Part 4 — Reserved addresses, sizes and quotas

**Why.** A subnet planned for exactly 16 VMs in a `/28` has room for 11 in AWS. Each provider keeps some
addresses of every subnet for its router, its DNS and the network and broadcast addresses (a cloud network has
no broadcast, but the last address is kept anyway). The numbers differ by provider, and so do the smallest and
largest subnets you may create.

**Why this design.** AWS reserves the first four addresses of each subnet (the network address, the VPC router, the DNS server and one held for future use) and the last address as the broadcast address, saying: "We do not support broadcast in a VPC, therefore we reserve this address."

In production,
underestimating reserved addresses causes sudden launch failures when an auto-scaling group or a load balancer
tries to claim a few spare addresses in a tight /28 subnet during a deployment.

**How.** In a subnet `10.32.1.0/24`:

| Address | AWS (5 reserved) | Azure (5 reserved) | Google Cloud (4 reserved) |
|---|---|---|---|
| `10.32.1.0` | network address | network address | network address |
| `10.32.1.1` | the VPC router | the default gateway | the default gateway |
| `10.32.1.2` | reserved; the DNS server is the VPC range's base + 2 | Azure DNS | usable |
| `10.32.1.3` | reserved for future use | Azure DNS | usable |
| `10.32.1.254` | usable | usable | reserved for future use |
| `10.32.1.255` | broadcast address (not supported, so reserved) | broadcast address | broadcast address |

And the sizes each allows (IPv4 unless named):

| | AWS | Azure | Google Cloud |
|---|---|---|---|
| subnet, IPv4 | `/28` to `/16` | `/29` to `/2` | `/29` to `/4` (Google recommends at most a `/8`) |
| network range, IPv4 | VPC: `/28` to `/16`, plus secondary ranges | the address space you give the VNet | no range of its own; each subnet has one |
| subnet, IPv6 | `/44` to `/64`, in steps of 4 | exactly `/64` | `/64` |

The usable count is the subnet's size minus the reserved addresses:

$$\text{usable} = 2^{32-p} - r$$

where $p$ is the prefix length and $r$ the provider's reserved count. For the smallest subnets: an AWS `/28`
gives $16 - 5 = 11$; an Azure `/29` gives $8 - 5 = 3$; a Google Cloud `/29` gives $8 - 4 = 4$.

One AWS detail catches people out: the DNS server is at the **VPC's** base + 2, not each subnet's. In a VPC
`10.32.0.0/16`, every VM asks `10.32.0.2`, even a VM in `10.32.16.0/20`, whose own `.2` is reserved and unused.

```show
title: "A /28 on AWS: who has which address"
text: "Simulated: subnet 10.32.240.0/28 in VPC 10.32.0.0/16, and the addresses a new VM may and may not get."
simplifies: "One subnet and one VM; the VPC router and DNS server are drawn as boxes, though they are the provider's hosts."
stage:
  nodes:
    vm: {at: [100, 160], kind: host, label: "vm1 10.32.240.4"}
    rtr: {at: [440, 60], kind: router, label: "VPC router .1"}
    dns: {at: [440, 260], kind: server, label: "DNS 10.32.0.2"}
  links: [vm-rtr, rtr-dns]
tables:
  "10.32.240.0/28":
    columns: [address, use]
    rows: []
simulate:
  - caption: "AWS reserves the first four addresses: .0 the network, .1 the VPC router, .2 and .3 kept by AWS. The last, .15, is the broadcast address."
    tables: {"10.32.240.0/28": {set: [[".0", "network"], [".1", "VPC router"], [".2", "reserved"], [".3", "reserved"], [".15", "broadcast"]]}}
  - caption: "So the first address a VM can get is .4, and the last is .14: eleven addresses in all."
    tables: {"10.32.240.0/28": {set: [[".4 to .14", "VMs: 11"]]}}
  - caption: "vm1 sends its traffic to its gateway, the VPC router at .1 of its own subnet."
    send: [{from: vm, to: rtr, label: "to gateway .1", color: "#e8590c"}]
  - caption: "For DNS it asks the VPC's base + 2, 10.32.0.2, not its subnet's .2. In the end the subnet's .2 stays reserved and unused."
    send: [{path: [vm, rtr, dns], label: "DNS query", color: "#1c7ed6"}]
```

**Predict.** An Azure team copies an AWS plan that uses `/28` subnets for a few appliances. Will the plan work
in Azure as it is, and how many addresses will each subnet give them?

<details class="deeper"><summary>Answer</summary>

Yes: Azure allows subnets from `/29` up, so `/28` is allowed, and it reserves five addresses as AWS does, so each
`/28` still gives 11. Copying the other way, an Azure plan with `/29` subnets, fails in AWS, whose smallest
subnet is `/28`.

</details>

```quiz
question: "How many addresses can VMs use in a Google Cloud subnet 10.32.1.0/29?"
choices:
  - text: "4: eight addresses, minus the network, gateway, second-to-last and broadcast addresses"
    correct: true
    why: "Google Cloud reserves four addresses in each primary range, so a /29 gives 8 − 4 = 4."
  - text: "3, as in Azure"
    why: "Azure reserves five addresses; Google Cloud reserves four, so the same /29 gives one more."
  - text: "6, as on a physical LAN"
    why: "A LAN loses only the network and broadcast addresses. A cloud also keeps the gateway and, in Google Cloud, the second-to-last address."
```

### Quotas that shape a design

**Why.** The sizes above cap one subnet. **Quotas** cap how many things an account may hold: networks, ranges,
subnets, routes, rules. They are counted per account (per subscription in Azure, per project in Google Cloud)
and, on AWS, per region unless the page says otherwise. A design that needs more than a default must ask for an
increase before it is built, or change shape: more accounts, fewer routes, a summary route instead of many.

**What it buys us, and consequences.** AWS says quotas help protect you from unexpected excessive provisioning and from malicious actions that could dramatically raise your costs; the documentation does not say what else a quota protects. Ignoring fixed quotas breaks real networks in subtle ways.

For example, an AWS VPC route table accepts at most 100 propagated BGP routes and that cap cannot be raised;
AWS says to advertise a default route if you need more prefixes ([AWS, *Amazon VPC quotas*](https://docs.aws.amazon.com/vpc/latest/userguide/amazon-vpc-limits.html)).

On Direct Connect, advertising more prefixes than the allocation for a virtual interface puts the BGP session into an idle state, reported as down ([AWS, *AWS Direct Connect quotas*](https://docs.aws.amazon.com/directconnect/latest/UserGuide/limits.html)).

**How.** The defaults that most often decide a network design, as the providers' quota pages list them (read on
Dec 25, 2026; "adjustable" means you can ask for more):

| What is capped | AWS (default) | Azure (limit per subscription, per region) | Google Cloud |
|---|---|---|---|
| networks | 5 VPCs per region, adjustable to hundreds | 1,000 virtual networks | "networks per project": a quota whose value the console shows |
| address ranges in one network | 5 IPv4 ranges per VPC, adjustable up to 50 | not listed | subnet ranges per VPC network: a quota (console); fixed: 1 primary and at most 170 secondary ranges per subnet |
| subnets | 200 per VPC, adjustable | 3,000 per virtual network | counted as subnet ranges, above |
| route tables | 200 per VPC, adjustable | 600 route tables | not listed; routes are counted per network (next row) |
| routes in one table | 500 routes you add, adjustable up to 1,000; 100 learned (propagated) routes, fixed | 1,000 routes per route table | static routes per network: a quota (console) |
| packet filters | 5 security groups per network interface (up to 16); 60 inbound and 60 outbound rules per group | 2,000 rules per network security group | not on the VPC quota page |
| network ACLs | 20 inbound and 20 outbound rules per ACL, adjustable up to 40 each | no such object | no such object |
| peering | not covered here | 650 peerings per virtual network | peerings per VPC network: a quota (console) |

How to read it:

- **AWS's VPC quota is small on purpose.** Five VPCs per region fits a single team. Part 1's split, one
  account per environment, also spreads the VPCs over accounts, so each account stays far below it.
- **AWS multiplies two quotas.** Security groups per interface times rules per group can't exceed 1,000. Five
  groups of 60 rules is 300; raising rules per group to 250 needs groups per interface lowered to 4.
- **Azure lists its maximums.** Microsoft says it has raised its networking defaults to their maximums, so
  the Azure numbers can't go higher.
- **Google gives values in the console**, not on the page. Read them for your own project before planning.

```show
title: "The sixth VPC"
text: "Simulated: one AWS account at its default quota of five VPCs in a region."
simplifies: "The request for an increase is one step; in a real account a person or a ticket approves it, which takes time."
stage:
  nodes:
    team: {at: [80, 160], icon: "👤", label: "team: tofu apply"}
    api: {at: [440, 160], kind: cloud, label: "EC2 API, us-east-2"}
    sq: {at: [800, 160], kind: server, label: "Service Quotas"}
  links: [team-api, team-sq]
tables:
  "VPCs in us-east-2":
    columns: [item, value]
    rows:
      - ["in use", "5"]
      - ["quota", "5"]
simulate:
  - caption: "The account already holds five VPCs in us-east-2, its default quota."
  - caption: "The team's plan adds a sixth VPC. The API refuses the call because the quota is reached; nothing is created."
    send: [{from: team, to: api, label: "CreateVpc", color: "#c92a2a", drop: "quota reached"}]
  - caption: "The team asks Service Quotas, AWS's place for quota requests, to raise VPCs per region to 10."
    send: [{from: team, to: sq, label: "increase to 10", color: "#1c7ed6"}]
    tables: {"VPCs in us-east-2": {set: [["quota", "10"]]}}
  - caption: "Once the increase is granted, the same apply succeeds. In the end the design worked, but only because someone checked the quota before the day it was needed."
    send: [{from: team, to: api, label: "CreateVpc", color: "#2b8a3e"}]
    tables: {"VPCs in us-east-2": {set: [["in use", "6"]]}}
```

```quiz
question: "Each network interface in an AWS design uses 5 security groups. A team asks for 250 inbound rules per group. What happens?"
choices:
  - text: "It can't be granted as asked: 5 groups times 250 rules is 1,250, above the 1,000 that the two quotas may multiply to"
    correct: true
    why: "AWS caps groups per interface times rules per group at 1,000, so the team must use fewer groups per interface or fewer rules."
  - text: "It is granted, because rules per group is adjustable"
    why: "It is adjustable, but not on its own: the product with groups per interface still has to stay at 1,000 or below."
  - text: "Nothing needs to change, because rule quotas apply per VPC, not per group"
    why: "The quota is per security group, and separately for inbound and outbound rules."
```

## Part 5 — What a data path costs

**Why.** A router in your own data center costs the same whether its links are busy or idle. A cloud
provider puts a meter on many paths: it charges by the gigabyte when traffic crosses certain boundaries, and
by the hour for some devices in the path.

Two designs that both work can differ a lot in monthly cost only
because one of them sends its traffic across a metered boundary. So a cloud design draws each busy path and
asks: which boundaries does it cross, and which devices does it pass?

**Why this design, and the trade-off.** AWS charges separately for traffic within a zone, across zones, through a network address translation (NAT) gateway and out to the internet; the pricing pages do not say why the lines fall where they do.

The result is a trade-off between resilience and cost: spreading a chatty database or message broker across multiple zones protects against a
zone failure, but every replicated byte crosses a metered boundary in both directions. Traffic to S3, AWS's object store, through a NAT gateway is charged per gigabyte processed, and AWS suggests a gateway endpoint to cut that cost (both are explained below the table).

**How.** The structure on AWS, whose virtual machine service is Elastic Compute Cloud (EC2). Prices are per GB and listed per region on the pricing pages, and they change,
so this table gives what is charged, not how much:

| Path | What AWS charges | Source |
|---|---|---|
| between two resources in one zone, over private addresses | no data transfer charge in AWS's own same-zone example | AWS, *Amazon VPC pricing* |
| between zones of one region | charged "in" and "out": a resource is metered for both directions, so one transfer is two line items on the bill | AWS, *Global Network FAQs*; *Understanding data transfer charges* |
| between regions | charged out of the source region; nothing into the destination region | AWS, *Understanding data transfer charges* |
| in from the internet | no charge | same |
| out to the internet | per GB, in tiers by monthly volume; 100 GB a month free across services | AWS, *Amazon EC2 On-Demand Pricing* |
| through a NAT gateway | per hour it exists, plus per GB it processes, whatever the source or destination | AWS, *Amazon VPC pricing* |
| through a gateway endpoint to S3 or DynamoDB | no hourly and no processing charge | AWS, *Gateway endpoints* |
| between an Application Load Balancer and its targets, over private addresses | free in and out | AWS, *Global Network FAQs* |
| through a Network Load Balancer with cross-zone load balancing on | EC2 data transfer charges apply | AWS, *Edit target group attributes for your Network Load Balancer* |

For scale, one example: as listed for US East (Ohio) on Dec 25, 2026, a NAT gateway cost $0.045 per hour and
$0.045 per GB it processed. Read the page for your own region.

Three design rules follow from the table:

- **One NAT gateway per zone.** A NAT gateway lets private instances start
  connections out, and lives in one zone. AWS gives two reasons for one per zone: if a shared gateway's zone
  fails, instances in the other zones lose internet access, and an instance in another zone pays
  cross-zone transfer on top of the gateway's processing.
- **A gateway endpoint for S3 and DynamoDB.** Without one, a private subnet reaches S3
  through the NAT gateway and pays its processing. A gateway endpoint is a route whose destination is the
  service's prefix list (its address ranges in this region); the more specific route wins, and the traffic
  goes to the service directly. It exists only for those two services.
- **Know each load balancer's cross-zone setting.** Cross-zone load balancing lets a load balancer's node in
  one zone send to targets in every zone. On an Application Load Balancer it is always on at the load
  balancer and can be turned off per target group; on a Network Load Balancer it is off by default.
  Off keeps traffic in its zone, but each zone then needs enough targets of its own.

AWS now also offers a *regional* NAT gateway that expands into each zone where you have workloads ([announced
in November 2025](https://aws.amazon.com/about-aws/whats-new/2025/11/aws-nat-gateway-regional-availability/)); its hourly
charge is per zone. The labs model the zonal kind. The other two clouds, as their pricing pages state:

| | Azure (*Bandwidth pricing*) | Google Cloud (*Network pricing*) |
|---|---|---|
| within one zone | free | no charge over internal IPv4 or any IPv6 address in the same VPC network |
| between zones of a region | the page lists no separate price for it | per GiB, even between VMs in the same subnet; traffic to an external IPv4 address always leaves the zone |
| between regions | outbound charged, inbound free | per GiB, priced by source and destination region |
| out to the internet | tiers by monthly volume, priced by source continent | per GiB by source; Premium Tier (the default) or the cheaper Standard Tier |
| in from the internet | free | free |

<details class="deeper"><summary>Going deeper: the first gateway endpoint</summary>

The S3 endpoint came first, in May 2015: until then, reaching S3 from instances meant using an internet gateway and potentially managing NAT instances ([Barr, 2015](https://aws.amazon.com/blogs/aws/new-vpc-endpoint-for-amazon-s3/)).

</details>

```show
title: "Three ways from zone b to S3"
text: "Simulated: an instance in zone b's private subnet copies data to S3 in its own region, with three different route tables."
simplifies: "S3 is one box and each route change is one step; prices are left out, only which meters run is shown."
stage:
  nodes:
    vm: {at: [80, 260], kind: host, label: "vm-b, zone b"}
    nata: {at: [440, 60], kind: gateway, label: "nat-a, zone a"}
    natb: {at: [440, 260], kind: gateway, label: "nat-b, zone b"}
    gwe: {at: [440, 400], kind: router, label: "S3 gateway endpoint"}
    s3: {at: [800, 260], kind: cloud, label: "S3, same region"}
  links: [vm-nata, vm-natb, vm-gwe, nata-s3, natb-s3, gwe-s3]
tables:
  "meters running":
    columns: [route to S3, cross-zone, NAT per GB]
    rows: []
simulate:
  - caption: "The private route table sends 0.0.0.0/0 to nat-a, in zone a. vm-b's data crosses from zone b to zone a, then nat-a processes every gigabyte."
    send: [{path: [vm, nata, s3], label: "copy to S3", color: "#c92a2a"}]
    tables: {"meters running": {set: [["via nat-a", "yes", "yes"]]}}
  - caption: "Zone b gets its own NAT gateway and its route table points at nat-b. The data stays in zone b; nat-b still processes every gigabyte."
    send: [{path: [vm, natb, s3], label: "copy to S3", color: "#e8590c"}]
    tables: {"meters running": {set: [["via nat-b", "no", "yes"]]}}
  - caption: "A gateway endpoint adds a route for S3's prefix list. It is more specific than 0.0.0.0/0, so S3 traffic takes it and skips the NAT gateway."
    send: [{path: [vm, gwe, s3], label: "copy to S3", color: "#2b8a3e"}]
    tables: {"meters running": {set: [["via endpoint", "no", "no"]]}}
  - caption: "In the end the same copy went from two meters to none: S3 in the same region adds no data transfer charge, and the endpoint has no hourly or processing charge."
```

**Predict.** A batch job moves to zone c, which has no NAT gateway, so its route sends `0.0.0.0/0` to nat-a.
It downloads 2,000 GB a day from a partner's server on the internet. Data in from the internet is free. Which
charges does the move add?

<details class="deeper"><summary>Answer</summary>

Two. nat-a processes every gigabyte whatever its direction, so the 2,000 GB of downloads are processed there. And
the downloads cross from zone a to zone c, which is metered in each direction. A NAT gateway in zone c removes
the cross-zone part; the processing stays, because the job still needs NAT to reach the internet.

</details>

```quiz
question: "Why does AWS suggest a NAT gateway in each zone that has resources, rather than one gateway the whole VPC shares?"
choices:
  - text: "A NAT gateway lives in one zone: sharing it couples every zone to that zone's failure and adds cross-zone charges"
    correct: true
    why: "If the gateway's zone fails, the other zones lose internet access, and traffic from other zones pays to cross to it."
  - text: "A NAT gateway can only serve subnets in its own zone"
    why: "It serves any subnet whose route points at it, in any zone of the VPC; that is exactly what makes sharing possible and costly."
  - text: "One NAT gateway can't carry more than one zone's traffic"
    why: "AWS documents it scaling to 100 Gbps; the reasons are failure and cost, not bandwidth."
```

```quiz
question: "Private subnets send most of their NAT gateway traffic to S3 in the same region. What removes the NAT processing charge for it?"
choices:
  - text: "A gateway endpoint for S3, added to the private subnets' route tables"
    correct: true
    why: "Its prefix-list route is more specific than the default route, so S3 traffic skips the NAT gateway; the endpoint itself has no charge."
  - text: "A NAT gateway in each zone"
    why: "That removes cross-zone charges, but every gigabyte still passes a NAT gateway and is processed."
  - text: "Turning on cross-zone load balancing"
    why: "That changes how a load balancer spreads requests over targets; it has nothing to do with the path to S3."
```

## Part 6 — Landing zones and who owns the network

**Why.** Part 1 split environments into accounts. With twenty accounts, someone has to decide who builds the
VPCs, who may attach to the transit gateway, and what no account may do, however much its own administrators
want to. A **landing zone** settles that before the first team arrives: an account structure, a central
network, and guardrails every account inherits, so each new account starts inside the rules.

**What it buys us, and why this design.** As account counts grow, two failure modes compete: if the central
network team approves every change manually, delivery stalls; if every application account gets unrestricted
administrator rights, one well-meaning engineer can attach an internet gateway to a private database VPC or
spin up an overlapping range.

A landing zone separates *guardrails* from *delegation*. Service control policies (defined below) set the maximum permissions for IAM users and roles in member accounts, including the root user, while shared transit
gateways or shared VPCs let the platform team own routing once and let application teams launch workloads
freely inside those boundaries.

The trade-off is governance discipline: overly broad denies block legitimate
work, while shared VPCs couple multiple teams to the owner's subnet and route-table lifecycle.

**How.** On AWS it takes four pieces:

- **AWS Organizations** holds the accounts as a tree: one root, then **organizational units** (OUs), which can
  nest, then accounts. The management account creates the organization; the others are member accounts. A
  policy attached to an OU applies to every account below it.
- **A central network.** The transit gateway, the links to the data center and the path to the internet sit in
  one account the network team runs. AWS Resource Access Manager (RAM) shares the transit gateway with other
  accounts; each then attaches its own VPCs, and either side can delete an attachment.
- **VPC sharing.** Instead of a VPC per account, the account that owns a VPC shares subnets with participant
  accounts in the same organization. Participants launch their instances into the shared subnets. Customers with
  many VPCs to connect had asked for central control and for ways to save IPv4 addresses (see the Introduction).
- **Service Control Policies (SCPs).** An SCP sets the most that the users and roles of member accounts may
  do. It grants nothing, and it doesn't affect the management account. A deny in an SCP holds even against a
  role with full administrator rights in that account.

Who may do what in a shared VPC ([AWS, *Responsibilities and permissions for owners and participants*](https://docs.aws.amazon.com/vpc/latest/userguide/vpc-share-limitations.html)):

| | owner account | participant account |
|---|---|---|
| subnets, route tables, network ACLs | creates and changes them | can read them, can't change them |
| internet gateways, NAT gateways, peering, transit gateway attachments | owner only | can't create them |
| security groups | its own; can share them with participants | creates its own, and may reference others' as `account/sg-id` |
| network interfaces and instances | can see participants', can't change them | creates its own; they count against the participant's quotas |

An SCP from AWS's own guidance, for spoke accounts that must reach the internet only through a central
inspection VPC (AWS Prescriptive Guidance, *Prevent internet access at the account level*; its second statement,
for Global Accelerator, is left out here):

```json
{
  "Effect": "Deny",
  "Action": ["ec2:AttachInternetGateway", "ec2:CreateInternetGateway", "ec2:CreateVpcPeeringConnection",
             "ec2:AcceptVpcPeeringConnection", "ec2:CreateEgressOnlyInternetGateway"],
  "Resource": "*"
}
```

- `Effect: Deny`: refuse the listed calls, whatever the account's own policies allow.
- `Action`: creating or attaching an internet gateway (direct internet access), creating or accepting a
  peering (indirect access through another VPC), and creating an egress-only internet gateway (outbound IPv6).
- `Resource: "*"`: every resource. Attached to the OU of the spoke accounts, it applies to each of them.

The same jobs in the other clouds:

| | AWS | Google Cloud | Azure |
|---|---|---|---|
| the tree of units | organization, OUs, accounts | organization, folders, projects | management groups, subscriptions |
| one network used by many units | VPC sharing | Shared VPC: a host project owns the network; service projects attach to it, each to one host only, all in one organization | (none; spokes peer to a hub) |
| the central network | the network account | the host project | the Connectivity subscription, which holds the hubs |
| guardrails | SCPs | not covered here | Azure Policy on the management groups, inherited by each subscription |

In an Azure landing zone, spoke virtual networks live in *workload landing zone subscriptions* and peer with the
hub in the Connectivity subscription; the platform team runs the hub ([Microsoft Learn, *Hub-spoke network
topology in Azure*](https://learn.microsoft.com/en-us/azure/architecture/networking/architecture/hub-spoke)).

**Share one VPC, or give each account its own?** AWS describes VPC sharing for applications that need a lot
of connectivity between them and sit inside the same trust boundary: fewer VPCs, while accounts still separate
billing and access. A VPC per account, joined by a transit gateway, fits when a team needs its own route tables
and gateways, or when the network boundary should match the account boundary. That second half is a design
judgment, not a provider rule.

```show
title: "Who may change the shared network"
text: "Simulated: a network account owns a VPC and shares one subnet with an app account; an SCP sits on the app accounts' OU."
simplifies: "One subnet, one route table and one SCP; the sharing through RAM is one step."
stage:
  nodes:
    net: {at: [80, 60], icon: "👤", label: "network acct (owner)"}
    app: {at: [80, 300], icon: "👤", label: "app acct (participant)"}
    vpc: {at: [520, 60], kind: cloud, label: "vpc-shared"}
    rt: {at: [520, 300], kind: router, label: "route table rt-app"}
    org: {at: [860, 180], kind: server, label: "SCP on app OU"}
  links: [net-vpc, app-vpc, app-rt, net-rt, app-org]
tables:
  "what happened":
    columns: [action, result]
    rows: []
simulate:
  - caption: "The network account shares subnet-app-a with the app account through RAM. The app account now sees the subnet."
    send: [{from: net, to: vpc, label: "share subnet", color: "#1c7ed6"}]
    tables: {"what happened": {set: [["share subnet", "done (owner)"]]}}
  - caption: "The app team launches an instance and creates its own security group in the shared subnet. Participants may."
    send: [{from: app, to: vpc, label: "instance + SG", color: "#2b8a3e"}]
    tables: {"what happened": {set: [["instance, SG", "allowed"]]}}
  - caption: "The app team tries to add a route to rt-app. Only the owner may change route tables in a shared VPC."
    send: [{from: app, to: rt, label: "CreateRoute", color: "#c92a2a", drop: "owner only"}]
    tables: {"what happened": {set: [["app adds route", "refused"]]}}
  - caption: "In another VPC of its own, the app team's administrator tries to create an internet gateway. The SCP on its OU denies the call, administrator or not."
    send: [{from: app, to: org, label: "CreateInternetGateway", color: "#c92a2a", drop: "denied by SCP"}]
    tables: {"what happened": {set: [["app creates IGW", "refused"]]}}
  - caption: "The network team changes rt-app instead. In the end the network team owns every path, and app teams own their instances and security groups."
    send: [{from: net, to: rt, label: "CreateRoute", color: "#2b8a3e"}]
    tables: {"what happened": {set: [["owner adds route", "done"]]}}
```

**Predict.** An SCP on the workloads OU allows every EC2 action. A developer in a workload account has no IAM
policy at all. Can the developer create a VPC?

<details class="deeper"><summary>Answer</summary>

No. An SCP only sets the most an account's users and roles may do; it grants nothing. The developer still
needs an IAM policy (AWS Identity and Access Management, the permissions inside the account) that allows the
call. Both have to allow it.

</details>

```quiz
question: "In a shared VPC, an app team in a participant account wants its subnet's traffic sent through a new firewall. Who changes the route table?"
choices:
  - text: "The owner account: participants can read the route tables of a shared VPC but can't change them"
    correct: true
    why: "Subnets, route tables and network ACLs belong to the VPC owner, which is what keeps the paths under the network team."
  - text: "The app team, because the subnet is shared with its account"
    why: "Sharing lets the participant launch resources into the subnet; it doesn't hand over the subnet's routing."
  - text: "Anyone in the organization, because RAM shares the whole VPC"
    why: "RAM shares subnets with named accounts or OUs, and the owner keeps the VPC, its route tables and its gateways."
```

## Part 7 — One route, end to end through PYITE's model

**Why.** In this module you stop typing `ip route` yourself. You write OpenTofu with the real AWS provider, a mock
of the AWS API, [moto](https://docs.getmoto.org/en/latest/index.html), stores what you ask for, and a reconciler, cloudsync, turns it into Linux on the lab's nodes.

When a packet
doesn't do what your code says, you need to know each step, so you can find the one that didn't happen.

**Why this design.** This lab's reconciler compares the desired state stored in the API with what is applied on each node and applies only the difference, so drift heals on the next pass. The cost is eventual consistency: a short polling delay between the API write and the data-plane change.

Kubernetes is built on the same idea. Its documentation illustrates a control loop with a room thermostat: you set the temperature you want, and the thermostat acts to bring the actual temperature closer to it ([Kubernetes, *Controllers*](https://kubernetes.io/docs/concepts/architecture/controller/)).

**How.** Follow one resource. Your code sends private subnets' default traffic to a NAT gateway:

```text
resource "aws_route" "private_default" {
  route_table_id         = aws_route_table.private.id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.a.id
}
```

- `route_table_id`: the route table the route goes in, here the one tagged `Name = rt-private`.
- `destination_cidr_block`: the destination this route matches; `0.0.0.0/0` matches everything, so it is the
  default route.
- `nat_gateway_id`: the target. A route names exactly one target: a NAT gateway here, an internet gateway, a
  peering connection or a transit gateway elsewhere.

What happens after `tofu apply`, step by step:

1. **The API call.** OpenTofu's AWS provider sends `CreateRoute` with the route table's id, the destination and
   the NAT gateway's id, the call AWS documents. The lab's provider block points every endpoint at
   `http://api:5000`, where moto listens.
2. **moto stores it.** moto answers as AWS would and adds the route to `rtb-…` in memory. No packet has moved.
3. **cloudsync reads it.** Every 2 seconds, `cloudsync` on node `api` takes a snapshot of moto with ordinary boto3
   calls (`DescribeRouteTables`, `DescribeNatGateways` and the rest) and runs one module per construct over it.
4. **`routes.py` works out the Linux.** Each route table becomes a kernel table on the VPC router: a number from
   100 up, given the first time cloudsync sees the table and kept across restarts, and a name in
   `/etc/iproute2/rt_tables` from the table's Name tag.

   For this route it writes one item,
   `route table 102 0.0.0.0/0`, whose command is
   `ip route replace 0.0.0.0/0 via 10.20.1.20 dev eth2 onlink table 102`: the NAT gateway's address, and the
   router port the lab's map (`/etc/pyite/cloudsync.yaml`) says it hangs off.

   The association is a separate item:
   an `ip rule` per VM port, `iif <port> lookup 102`, then a rule that drops what the table doesn't route.
5. **The node agent applies the difference.** `pyite-cloudsync-agent` on the VPC router fetches
   `http://api:5001/state/<node>.json` every 2 seconds, compares it with what it applied last
   (`/var/lib/cloudsync/applied.json`), undoes items that went away or changed, applies new ones, and appends
   each step to `/var/log/cloudsync.log` with the AWS object it came from.

```mermaid
sequenceDiagram
  participant T as ctl: tofu
  participant M as api: moto
  participant S as api: cloudsync
  participant A as vrouter: agent
  T->>M: CreateRoute
  M-->>T: return true
  S->>M: DescribeRouteTables
  M-->>S: rt-private, new route
  A->>S: GET /state/vrouter.json
  S-->>A: items, generation 7
  A->>A: ip route replace … table 102
```

You read every step back in the lab. On the VPC router, `tail /var/log/cloudsync.log` shows the agent's lines:

```text
2026-12-23 10:14:02 generation 7: 23 items
2026-12-23 10:14:02 apply route table 102 0.0.0.0/0  (rtb-0a1… (rt-private) route 0.0.0.0/0)
```

- `generation 7`: the seventh version of this node's desired state; it goes up only when an item changes.
- `apply` and the item's id: what the agent made true. A command that failed is logged above it as `FAILED`
  with its error, and the agent tries it again on the next pass.
- the part in brackets: the AWS object it comes from, so you can find it in your code.

On `api`, `cloudsync show vrouter` prints every item for the router with its commands, and `cloudsync
warnings` lists what moto holds that the lab can't build, such as a route to a target that isn't modeled. The
log names items, not their commands; `show` gives both. Then `ip route show table rt-private` on the router
shows the route itself.

```show
title: "tofu apply, step by step, to a line in cloudsync.log"
text: "Simulated: the aws_route above, followed through the lab's programs to the VPC router vrouter."
simplifies: "cloudsync and the agent each poll every 2 seconds; here each poll is one step, and only this route's item is shown."
stage:
  nodes:
    ctl: {at: [80, 60], icon: "⌨", label: "ctl: tofu apply"}
    moto: {at: [420, 60], kind: cloud, label: "api: moto :5000"}
    sync: {at: [760, 60], kind: server, label: "api: cloudsync :5001"}
    vr: {at: [760, 260], kind: router, label: "vrouter: agent"}
  links: [ctl-moto, moto-sync, sync-vr]
tables:
  "the route":
    columns: [where, form]
    rows: []
simulate:
  - caption: "The AWS provider sends CreateRoute to moto: rt-private's id, 0.0.0.0/0, the NAT gateway's id. moto stores it and answers true."
    send: [{from: ctl, to: moto, label: "CreateRoute", color: "#1c7ed6"}, {from: moto, to: ctl, label: "true", color: "#1c7ed6", at: 0.7}]
    tables: {"the route": {set: [["moto", "route in rtb-0a1…"]]}}
  - caption: "On its next pass cloudsync calls DescribeRouteTables, and routes.py turns the new route into one item for vrouter."
    send: [{from: sync, to: moto, label: "DescribeRouteTables", color: "#1c7ed6"}, {from: moto, to: sync, label: "route tables", color: "#1c7ed6", at: 0.7}]
    tables: {"the route": {set: [["cloudsync", "item: route table 102 0.0.0.0/0"]]}}
  - caption: "vrouter's agent fetches its state, sees generation 7 with one new item, and runs its command."
    send: [{from: vr, to: sync, label: "GET state", color: "#2b8a3e"}, {from: sync, to: vr, label: "generation 7", color: "#2b8a3e", at: 0.7}]
    tables: {"the route": {set: [["vrouter", "ip route replace 0.0.0.0/0 … table 102"]]}}
  - caption: "The agent logs 'apply route table 102 0.0.0.0/0' with rtb-0a1…'s name. In the end a packet from a private subnet would now leave through the NAT gateway."
    tables: {"the route": {set: [["cloudsync.log", "apply route table 102 0.0.0.0/0"]]}}
```

**Predict.** You delete the `aws_route` block and apply again. What do moto, cloudsync and the agent each do, and
what line appears in `cloudsync.log`?

<details class="deeper"><summary>Answer</summary>

OpenTofu sends `DeleteRoute` and moto drops the route. On its next pass cloudsync no longer produces the item,
so vrouter's document has a new generation without it. The agent sees an item that went away, runs its undo
command, `ip route del 0.0.0.0/0 table 102`, and logs `undo  route table 102 0.0.0.0/0`. Both loops run every
2 seconds, so the route is gone from the router a few seconds after the apply.

</details>

```quiz
question: "tofu apply succeeded and moto shows your route, but `ip route show table rt-private` on the VPC router doesn't. Where do you look first?"
choices:
  - text: "`cloudsync warnings` on api and `/var/log/cloudsync.log` on the router: either cloudsync couldn't build the route, or the agent's command failed"
    correct: true
    why: "Between moto and the kernel there are only cloudsync's plan and the agent's commands; one warns, the other logs FAILED."
  - text: "The OpenTofu state file, because the apply must have been partial"
    why: "moto already shows the route, so the API call worked; the gap is after the API."
  - text: "Nowhere: moto applies routes itself a few seconds later"
    why: "moto only stores the route and moves no packets; cloudsync and the node agent build the Linux."
```

## Part 8 — Where the mock stops

**Why.** A lab that answers like AWS can make you forget it isn't AWS. Knowing what the model leaves out tells
you which lab results you can carry to a real cloud and which you can't.

**How.** moto mocks the API: it stores objects and returns what AWS would, and moves no packets. cloudsync and the
agents build the data plane that it models, and only that. Not modeled in this module's labs:

| Not modeled | In a real cloud | In the lab |
|---|---|---|
| permissions (AWS Identity and Access Management) | a call without permission is refused, and a service control policy can refuse it above the account (Part 6) | the labs check no permissions |
| quotas and service limits | a call is refused when an account reaches a quota (Part 4) | no limits apply |
| prices | traffic between zones and regions, NAT gateways and load balancers are charged (Part 5) | nothing is charged |
| real latency between zones and regions | real distance and its delay | zones and regions are lab nodes; delay only where a lab sets it |
| what moto doesn't implement | the full API | where moto has no API, the lab builds that part and the workbook says so |
| state across restarts | objects persist | moto keeps everything in memory; a restart forgets it, and the lab re-runs its seed and your `tofu apply` |
| the provider's hosts | a virtual switch on every host (next reading) | one VPC router per VPC or zone |

```show
title: "What a lab can and can't show you"
text: "Simulated: three things that would go wrong in a real AWS account, and what the lab does with each."
simplifies: "The API and the data plane are one box each; the refusals are shown as AWS would report them."
stage:
  nodes:
    you: {at: [80, 160], icon: "👤", label: "you: tofu apply"}
    api: {at: [420, 160], kind: cloud, label: "API (moto in the lab)"}
    dp: {at: [760, 160], kind: router, label: "data plane"}
  links: [you-api, api-dp]
tables:
  "the lab shows it?":
    columns: [mistake, shown]
    rows: []
simulate:
  - caption: "A route to the wrong NAT gateway: the API stores it and the data plane follows it. The lab shows this exactly, in cloudsync.log and with ip route."
    send: [{path: [you, api, dp], label: "route, wrong target", color: "#e8590c"}]
    tables: {"the lab shows it?": {set: [["wrong target", "yes"]]}}
  - caption: "A role without permission to create routes: real AWS refuses the call. The lab checks no permissions, so it succeeds here."
    send: [{from: you, to: api, label: "CreateRoute", color: "#c92a2a", drop: "AccessDenied (real AWS)"}]
    tables: {"the lab shows it?": {set: [["no permission", "no"]]}}
  - caption: "A failover between zones measured at 1 second: the mechanism is real, the timing only as real as the delay the lab gives the link. In the end, trust the lab for behavior, not for real-world timings."
    tables: {"the lab shows it?": {set: [["zone timing", "mechanism only"]]}}
```

**Predict.** You restart the `api` node in the middle of a lab. What happens to moto's objects, to the routes
already on the VPC router, and to your OpenTofu state?

<details class="deeper"><summary>Answer</summary>

moto starts empty, because it keeps state only in memory. Your OpenTofu state still lists the old ids, which no
longer exist in moto. The routes on the router stay until cloudsync's next pass reads an empty moto and the
agent undoes them. The lab's way back is to re-run its seed and your `tofu apply`; the ids change, which the
workbook says where it matters.

</details>

```quiz
question: "A lab's `tofu apply` succeeds with a role that, in your company's real AWS account, has no permission to create routes. What does that tell you?"
choices:
  - text: "Nothing about permissions: the labs don't model permissions, so the real apply could still be refused"
    correct: true
    why: "The labs check behavior of the network; permissions, quotas and prices are outside the model."
  - text: "That the role has the permission after all"
    why: "The lab never checked it. Only the real account's permission policies can answer that."
  - text: "That moto passed the call to AWS to check it"
    why: "Nothing in the lab reaches AWS or the Internet; moto answers every call itself."
```

## One construct, three names

The constructs of this reading across the three clouds, as a first map (each lab's closing table goes further):

| What it does | AWS | Azure | Google Cloud |
|---|---|---|---|
| owns resources, permissions and bills | account | subscription | project |
| your private network | VPC (regional) | virtual network (regional) | VPC network (global) |
| a piece of it | subnet, in one availability zone | subnet, regional | subnet, regional |
| an isolated location in a region | availability zone (its zone ID names the place) | availability zone (logical number per subscription) | zone |
| addresses kept in each subnet | 5 | 5 | 4 |
| smallest IPv4 subnet | `/28` | `/29` | `/29` |
| join two networks with no overlap | VPC peering | virtual network peering | VPC Network Peering |
| one network used by many units | VPC sharing | none: spokes peer to a hub | Shared VPC |
| guardrails above the unit | service control policies | Azure Policy | not covered here |

```show
title: "One private network, three names"
text: "Simulated: the same idea, your private network in the cloud, looked up in each provider's words."
simplifies: "Each step is one row of the table above; the providers' own consoles and APIs are left out."
stage:
  nodes:
    idea: {at: [440, 180], icon: "📐", label: "your private network"}
    aws: {at: [100, 40], kind: cloud, label: "AWS"}
    azure: {at: [440, 360], kind: cloud, label: "Azure"}
    gcp: {at: [800, 40], kind: cloud, label: "Google Cloud"}
  links: [idea-aws, idea-azure, idea-gcp]
tables:
  "the names":
    columns: [construct, AWS, Azure, Google Cloud]
    rows: []
simulate:
  - caption: "Who owns it and pays for it: an AWS account, an Azure subscription, a Google Cloud project."
    ports: {aws:idea: "account", azure:idea: "subscription", gcp:idea: "project"}
    tables: {"the names": {set: [["owner", "account", "subscription", "project"]]}}
  - caption: "The network itself: a VPC and a virtual network are regional; Google's VPC network is global, one network across all regions."
    ports: {aws:idea: "VPC · regional", azure:idea: "VNet · regional", gcp:idea: {text: "VPC · global", tone: warn}}
    tables: {"the names": {set: [["network", "VPC, regional", "VNet, regional", "VPC network, global"]]}}
  - caption: "A piece of it: an AWS subnet sits in one zone; Azure and Google Cloud subnets cover the whole region."
    ports: {aws:idea: {text: "subnet · 1 zone", tone: warn}, azure:idea: "subnet · region", gcp:idea: "subnet · region"}
    tables: {"the names": {set: [["subnet", "one zone", "regional", "regional"]]}}
  - caption: "In the end the ideas match and the names differ; the two rows that change a design are Google's global network and AWS's one-zone subnet."
    ports: {aws:idea: "VPC peering", azure:idea: "VNet peering", gcp:idea: "Network Peering"}
    tables: {"the names": {set: [["join two networks", "VPC peering", "VNet peering", "VPC Network Peering"]]}}
```

## Summary

- A cloud network grows from one VPC to many, and almost every decision along the way can be changed later. The address
  ranges can't: overlapping networks can't be peered, and a VPC's first range can never be removed or resized.
- A separate account per environment keeps permissions, quotas and costs apart, so a mistake or a runaway test in dev
  stays in dev. It does not remove the need for separate address ranges.
- An AWS subnet lives in exactly one availability zone, so a service that must survive a zone failure needs a subnet, with
  its own range, in at least two zones. Azure and Google Cloud subnets are regional.
- An address plan is cut from the top down: one block for the cloud, then a block per region, a VPC per environment and
  subnets per zone and tier, with spare ranges kept at each level.
- Each provider keeps some addresses of every subnet (five on AWS and Azure, four on Google Cloud), and quotas cap how many
  VPCs, routes and rules an account may have, so a design checks both before it is built.
- Cloud paths are metered at the boundaries they cross and in the devices they pass. A NAT gateway per zone removes
  cross-zone transfer, and a gateway endpoint takes S3 traffic off the NAT gateway.
- A landing zone settles who owns the network: shared transit gateways or shared VPCs keep routing with one team, and
  service control policies cap what every member account may do.
- In the labs, moto stores what OpenTofu asks for, cloudsync works out the Linux settings, and an agent on each node applies
  the difference. Permissions, quotas, prices and real distance are not modeled.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Account | the container that owns cloud resources, pays for them and holds their permissions | Part 1 |
| Region | a separate geographic area of a provider, designed to be isolated from the others | Part 2 |
| Availability zone | an isolated location inside a region: one or more data centers with their own power and networking | Part 2 |
| Address plan | the written list of which range goes to which region, environment, VPC and subnet, with the spare ones | Part 3 |
| Overlap | two ranges that share at least one address | Concepts for this lesson |
| Reserved address | an address in a subnet that the provider keeps for its own use | Part 4 |
| Quota | a cap on how many of something one account, subscription or project may create | Quotas that shape a design |
| Data transfer charge | a price per gigabyte for traffic that crosses a boundary the provider meters | Part 5 |
| Gateway endpoint | a route to S3 or DynamoDB for the service's prefix list, with no hourly or processing charge | Part 5 |
| Landing zone | the multi-account setup made before teams arrive: account structure, central network, guardrails | Part 6 |
| Service control policy | a limit on what the users and roles of member accounts may do; it grants nothing | Part 6 |
| Reconciler | a program that compares desired state with actual state and applies only the difference | Part 7 |

## Check your understanding

1. Why would you keep prod and dev in separate accounts and still give them ranges that don't overlap?

   <details class="deeper"><summary>Answer</summary>

   Separate accounts keep permissions, quotas and costs apart. Separate ranges keep the option to join the
   networks later: peering and transit both refuse or can't route overlapping ranges.

   </details>

2. An AWS plan gives each VPC one private subnet. What does that subnet's zone mean for the service in it?

   <details class="deeper"><summary>Answer</summary>

   The whole subnet, and every VM in it, is in one zone; when that zone fails, the service fails. A second
   subnet in a second zone is the fix, and the plan needs a range for it.

   </details>

3. How many VMs fit in an AWS `/27`, and at which address is the first one?

   <details class="deeper"><summary>Answer</summary>

   $32 - 5 = 27$. The first four addresses are reserved, so the first VM gets base + 4.

   </details>

4. moto shows a route, and `cloudsync show vrouter` lists its item, but the route isn't in the router's table.
   Which file do you read next?

   <details class="deeper"><summary>Answer</summary>

   `/var/log/cloudsync.log` on the router: the agent logs each item it applied, and a `FAILED` line with the
   error for a command that didn't work.

   </details>

5. A private subnet in zone b sends its S3 traffic through a NAT gateway in zone a. Name the two charges that a
   gateway endpoint for S3 removes.

   <details class="deeper"><summary>Answer</summary>

   The NAT gateway's per-GB processing and the cross-zone transfer from zone b to zone a. The endpoint's route
   is more specific than the default route, so S3 traffic never reaches the NAT gateway (Part 5).

   </details>

```quiz
question: "Which of these can a lab in this module show you faithfully?"
choices:
  - text: "Which route table a subnet uses and where its default route sends a packet"
    correct: true
    why: "Route tables, associations and targets become kernel tables, ip rules and routes on the VPC router: that is what the model is built for."
  - text: "How long a real failover between two AWS zones takes"
    why: "Lab zones are nodes with no real distance; a timing is only as real as the delay the lab sets."
  - text: "Whether your role may create a route in your company's account"
    why: "The labs model no permissions; moto accepts the call."
```

## Where you'll see this

- `cloud-design-reading-under-the-hood`: the hosts under a VPC, which the VPC router in these labs stands in for.
- The `zones` series of this module: the address plan as an OpenTofu module with checks, a subnet per zone with
  a zone taken down, IPv6 subnets, two VPCs with the same range, and one VPC spread over two hosts.
- `platform-cloud-vpc-route-tables`: the same tables and `ip rule`s, built by hand, that `routes.py` writes for
  you here.
- `auto-opentofu`: the OpenTofu every lab of this module is written in.

## Reference

- AWS, [*Benefits of using multiple AWS accounts*](https://docs.aws.amazon.com/whitepapers/latest/organizing-your-aws-environment/benefits-of-using-multiple-aws-accounts.html) (whitepaper *Organizing Your AWS Environment Using Multiple Accounts*)
- AWS, [*Regions and Availability Zones*](https://docs.aws.amazon.com/global-infrastructure/latest/regions/aws-regions-availability-zones.html); [*AWS Availability Zones*](https://docs.aws.amazon.com/global-infrastructure/latest/regions/aws-availability-zones.html) (at least three per region, AZ IDs, per-account mapping)
- Amazon VPC User Guide, [*Subnets for your VPC*](https://docs.aws.amazon.com/vpc/latest/userguide/configure-subnets.html) (one zone per subnet); [*Subnet CIDR blocks*](https://docs.aws.amazon.com/vpc/latest/userguide/subnet-sizing.html) (`/28` to `/16`, five reserved, IPv6 sizes); [*VPC CIDR blocks*](https://docs.aws.amazon.com/vpc/latest/userguide/vpc-cidr-blocks.html) (secondary ranges, no resizing, Direct Connect gateway overlap)
- Amazon VPC Peering Guide, [*How VPC peering connections work*](https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-basics.html) (no overlapping ranges, not transitive)
- Amazon EC2 API Reference, [*CreateRoute*](https://docs.aws.amazon.com/AWSEC2/latest/APIReference/API_CreateRoute.html)
- Microsoft Learn, [*Azure Virtual Network FAQ*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-networks-faq) (five reserved, `/29` to `/2`, IPv6 `/64`, regional VNets spanning zones, no peering with overlap); [*What are Azure availability zones?*](https://learn.microsoft.com/en-us/azure/reliability/availability-zones-overview) (logical and physical zones)
- Google Cloud, [*Subnets*](https://docs.cloud.google.com/vpc/docs/subnets) (four reserved, `/29` to `/4`, expand but not shrink, no overlap with peered networks, IPv6 `/64`); [*VPC networks*](https://docs.cloud.google.com/vpc/docs/vpc) (global networks, regional subnets, auto mode `10.128.0.0/9`); [*Regions and zones*](https://docs.cloud.google.com/compute/docs/regions-zones)
- Amazon VPC User Guide, [*Amazon VPC quotas*](https://docs.aws.amazon.com/vpc/latest/userguide/amazon-vpc-limits.html) (VPCs per region, ranges per VPC, subnets, route tables, routes, security groups and rules and their 1,000 product, network ACL rules, participant accounts per shared VPC; read Dec 25, 2026; Part 4, Part 6)
- Microsoft Learn, [*Azure subscription and service limits, quotas, and constraints*](https://learn.microsoft.com/en-us/azure/azure-resource-manager/management/azure-subscription-service-limits) (networking limits per subscription per region, defaults raised to maximums; read Dec 25, 2026; Part 4)
- Google Cloud, [*Quotas and limits*](https://docs.cloud.google.com/vpc/docs/quota) for VPC (networks, subnet ranges, static routes and peerings as quotas shown in the console; 1 primary and 170 secondary ranges per subnet; read Dec 25, 2026; Part 4)
- AWS, [*Amazon VPC pricing*](https://aws.amazon.com/vpc/pricing/) (NAT gateway per hour and per GB processed whatever the source or destination, same-zone and same-region S3 example, gateway endpoints free, regional NAT gateway charged per zone; US East (Ohio) prices read Dec 25, 2026; Part 5)
- AWS, [*Amazon EC2 On-Demand Pricing*](https://aws.amazon.com/ec2/pricing/on-demand/), data transfer section (internet egress in volume tiers, 100 GB a month free; Part 5)
- AWS, [*Global Network FAQs*](https://aws.amazon.com/about-aws/global-infrastructure/global-network/faqs/) (data "in" and "out" charged across zones of a region; ALB and Classic Load Balancer private traffic free; Part 5)
- AWS Data Exports User Guide, [*Understanding data transfer charges*](https://docs.aws.amazon.com/cur/latest/userguide/cur-data-transfers-charges.html) (both directions metered within a region, inter-region charged out of the source, no charge from the internet in; Part 5)
- Amazon VPC User Guide, [*NAT gateway basics*](https://docs.aws.amazon.com/vpc/latest/userguide/nat-gateway-basics.html) (one zone, a gateway per zone for resilience, scaling to 100 Gbps); [*Pricing for NAT gateways*](https://docs.aws.amazon.com/vpc/latest/userguide/nat-gateway-pricing.html) (same zone or a gateway per zone, endpoints to cut cost); [*Regional NAT gateways*](https://docs.aws.amazon.com/vpc/latest/userguide/nat-gateways-regional.html) (Part 5)
- AWS PrivateLink Guide, [*Gateway endpoints*](https://docs.aws.amazon.com/vpc/latest/privatelink/gateway-endpoints.html) (S3 and DynamoDB only, prefix-list route, longest prefix match, no charge, same region; Part 5)
- Elastic Load Balancing, [*How Elastic Load Balancing works*](https://docs.aws.amazon.com/elasticloadbalancing/latest/userguide/how-elastic-load-balancing-works.html) (cross-zone defaults per load balancer type); [*Edit target group attributes for your Network Load Balancer*](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/edit-target-group-attributes.html) (data transfer charges with cross-zone on); [*Edit target group attributes for your Application Load Balancer*](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/edit-target-group-attributes.html) (always on at the load balancer, off per target group) (Part 5)
- Microsoft Azure, [*Bandwidth pricing*](https://azure.microsoft.com/en-us/pricing/details/bandwidth/) (same-zone free, inter-region outbound charged, ingress free, internet egress tiers; Part 5)
- Google Cloud, [*Network pricing*](https://cloud.google.com/vpc/network-pricing) (same-zone internal free, inter-zone per GiB, external IPv4 leaves the zone, inter-region VM-to-VM, Premium and Standard Tier; Part 5)
- AWS Organizations User Guide, [*Terminology and concepts*](https://docs.aws.amazon.com/organizations/latest/userguide/orgs_getting-started_concepts.html) (root, OUs, management and member accounts); [*Service control policies*](https://docs.aws.amazon.com/organizations/latest/userguide/orgs_manage_policies_scps.html) (maximum permissions, grant nothing, management account unaffected) (Part 6)
- AWS Prescriptive Guidance, [*Prevent internet access at the account level by using a service control policy*](https://docs.aws.amazon.com/prescriptive-guidance/latest/patterns/prevent-internet-access-at-the-account-level-by-using-a-service-control-policy.html) (the SCP shown, central inspection VPC; Part 6)
- Amazon VPC User Guide, [*Share your VPC subnets with other accounts*](https://docs.aws.amazon.com/vpc/latest/userguide/vpc-sharing.html) (owner and participants, same trust boundary); [*Responsibilities and permissions for owners and participants*](https://docs.aws.amazon.com/vpc/latest/userguide/vpc-share-limitations.html) (Part 6)
- Amazon VPC Transit Gateways, [*Transit gateways*](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-transit-gateways.html) (sharing through RAM, attachments); [*How AWS Transit Gateway works*](https://docs.aws.amazon.com/vpc/latest/tgw/how-transit-gateways-work.html) (most specific route first; The big picture, Part 6)
- Google Cloud, [*Shared VPC*](https://docs.cloud.google.com/vpc/docs/shared-vpc) (host and service projects, one host per service project, one organization; Introduction, Part 6)
- Microsoft Learn, [*What is an Azure landing zone?*](https://learn.microsoft.com/en-us/azure/cloud-adoption-framework/ready/landing-zone/) (platform and workload landing zones, management groups, Azure Policy inheritance; Introduction); [*Hub-spoke network topology in Azure*](https://learn.microsoft.com/en-us/azure/architecture/networking/architecture/hub-spoke) (hubs in the Connectivity subscription, spokes in workload landing zone subscriptions) (Part 6)
- Terraform AWS provider, [*aws_route*](https://github.com/hashicorp/terraform-provider-aws/blob/main/website/docs/r/route.html.markdown)
- moto documentation, [*Server mode*](https://docs.getmoto.org/en/latest/docs/server_mode.html)
- PYITE's `cloudsync` and `pyite-cloudsync-agent`: `images/auto/cloudsync/` in the PYITE repository (in a lab, `/opt/pyite/cloudsync` on node `api`)
- RFC 1918, [*Address Allocation for Private Internets*](https://www.rfc-editor.org/rfc/rfc1918.html), §2 and §3 (why private addresses exist, the three blocks; Part 3, Introduction)
- RFC 6598, [*IANA-Reserved IPv4 Prefix for Shared Address Space*](https://www.rfc-editor.org/rfc/rfc6598.html) §1 (100.64.0.0/10 shared address space and why providers asked for it; Part 3)
- RFC 919, [*Broadcasting Internet Datagrams*](https://www.rfc-editor.org/rfc/rfc919.html) (all-ones host number as the broadcast address; Part 4). AWS, [*Subnet sizing*](https://docs.aws.amazon.com/vpc/latest/userguide/subnet-sizing.html) (five reserved addresses and the broadcast reason); [*AZ IDs*](https://docs.aws.amazon.com/global-infrastructure/latest/regions/az-ids.html) (zone name mapping); [*Benefits of using multiple AWS accounts*](https://docs.aws.amazon.com/whitepapers/latest/organizing-your-aws-environment/benefits-of-using-multiple-aws-accounts.html) (account-level permissions and quotas; Introduction)
- AWS Direct Connect User Guide, [*AWS Direct Connect quotas*](https://docs.aws.amazon.com/directconnect/latest/UserGuide/limits.html) (BGP session route limits; Part 4)
- AWS What's New, [*Announcing Elastic IP Addresses and Availability Zones for Amazon EC2*](https://aws.amazon.com/about-aws/whats-new/2008/03/26/announcing-elastic-ip-addresses-and-availability-zones-for-amazon-ec2/), March 26, 2008; Jeff Barr, [*New EC2 Features: Static IP Addresses, Availability Zones, and User Selectable Kernels*](https://aws.amazon.com/blogs/aws/new-ec2-feature/), AWS News Blog, March 2008 (origin of availability zones; Introduction)
- Microsoft Azure Blog, [*Azure Availability Zones now available for the most comprehensive resiliency strategy*](https://azure.microsoft.com/en-us/blog/azure-availability-zones-now-available-for-the-most-comprehensive-resiliency-strategy/), March 30, 2018 (general availability; Introduction)
- Jeff Barr, [*New – VPC Endpoint for Amazon S3*](https://aws.amazon.com/blogs/aws/new-vpc-endpoint-for-amazon-s3/), AWS News Blog, May 11, 2015 (why gateway endpoints exist; Part 5)
- AWS What's New, [*AWS NAT Gateway now supports regional availability*](https://aws.amazon.com/about-aws/whats-new/2025/11/aws-nat-gateway-regional-availability/), November 19, 2025 (Part 5)
- AWS What's New, [*AWS Organizations Now Generally Available*](https://aws.amazon.com/about-aws/whats-new/2017/02/aws-organizations-now-generally-available/), February 27, 2017; [*AWS Control Tower is now generally available*](https://aws.amazon.com/about-aws/whats-new/2019/06/aws-control-tower-is-now-generally-available/), June 24, 2019 (Introduction)
- Evgeny Vaganov, [*VPC sharing: A new approach to multiple accounts and VPC management*](https://aws.amazon.com/blogs/networking-and-content-delivery/vpc-sharing-a-new-approach-to-multiple-accounts-and-vpc-management/), AWS Networking & Content Delivery Blog, January 11, 2019; Amazon VPC User Guide, [*Document history*](https://docs.aws.amazon.com/vpc/latest/userguide/WhatsNew.html) (VPC sharing, November 27, 2018) (Introduction)
- Neha Pattan, [*Getting started with Shared VPC*](https://cloud.google.com/blog/products/gcp/getting-started-with-shared-vpc), Google Cloud Blog, June 7, 2017 (Introduction)
- Kubernetes documentation, [*Controllers*](https://kubernetes.io/docs/concepts/architecture/controller/) (control loops and the thermostat comparison; Part 7)
