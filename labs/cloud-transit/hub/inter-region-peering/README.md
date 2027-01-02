# Two regions: peering transit gateways with static routes

## Introduction

**What inter-Region peering is.** An Amazon Web Services (AWS) transit gateway is a Regional router: it joins
the Virtual Private Clouds (VPCs) of one Region
(`cloud-transit-primer` tells the hub's story). A network that spans two Regions needs a hub in each, and a
link between the two hubs. That link is a **peering attachment**: to each hub, the other hub looks like one
more attachment, with routes that point at it (AWS, *How AWS Transit Gateway works*; *Transit gateway
peering attachments*).

**When peering arrived.** AWS announced inter-Region peering for Transit Gateway on December 3, 2019, so that
customers could "build global networks spanning multiple AWS Regions"
([AWS What's New, *AWS Transit Gateway now supports Inter-Region Peering*](https://aws.amazon.com/about-aws/whats-new/2019/12/aws-transit-gateway-supports-inter-region-peering/)),
about a year after AWS announced the transit gateway itself, on November 26, 2018.

**Where this lab fits.** This is the sixth and last lab of the series `cloud-transit-hub`. It builds on the
route tables of `cloud-transit-hub-segmentation` and the static routes of
`cloud-transit-reading-route-order`. After it, `cloud-transit-troubleshooting` ends the module.

## Before you start

- `cloud-transit-hub-segmentation`: `rt-spokes` and its `10.0.0.0/8` blackhole, which Part 2 has to get past.
- `cloud-transit-reading-route-order`: longest prefix first, and static routes in a transit gateway route table.
- The primer of this module, Part 2: association and propagation, which each side of the peering uses.

## Scenario

Pellmoor Freight is opening a West Coast depot, and its route-planning service will run in a second Amazon Web Services (AWS) Region, `us-west-2`, close to it. That Region needs its own transit gateway: a transit gateway is "a Regional virtual router". In this lab you build Region 2 with OpenTofu, peer its transit gateway with the one you have, and route prod to the new Virtual Private Cloud (VPC), `vpc-west`, and back, while dev stays out. Last, you give the link between the two hubs a delay of your own and watch it in every round trip.

| Node | Role | Addresses |
|---|---|---|
| `ctl` | you: OpenTofu, now with two AWS providers | `10.250.0.10` |
| `hub` | `tgw` in `us-east-1`, Autonomous System (AS) 64512: `rt-spokes` (prod, dev), `tgw-rt` (shared, egress, the virtual private network, VPN) | peering link `10.255.100.0` (`eth7`) |
| `hub2` | `tgw-west` in `us-west-2`, AS 64513, route table `tgw-west-rt`; idle until you create it | peering link `10.255.100.1` (`eth2`); `vpc-west`'s attachment `10.255.5.1` (`eth1`) |
| `r-west`, `west1` | `vpc-west`'s router (`10.5.0.0/16`) and its virtual machine (VM) | `west1` `10.5.1.10`, "hello from west1" on port 80 |
| `prod1`, `dev1` | VMs in `vpc-prod` and `vpc-dev`, Region 1 | `10.1.1.10`, `10.2.1.10` |

## Concepts for this lab

**A peering attachment is an attachment.** Two transit gateways, in one Region or two, are joined by a *peering attachment*. One side creates it and names the other transit gateway; "the owner of the peer transit gateway (also referred to as the *accepter transit gateway*) must accept the request" (AWS, *Transit gateway peering attachments*). Until then it carries nothing. Like a VPC attachment, it is associated with one route table on each side, the table that decides where traffic *arriving* over the peering goes.

**Static routes only.** A VPC attachment propagates its VPC's range; a VPN attachment propagates what Border Gateway Protocol (BGP) learns. A peering attachment does neither: "For transit gateway peering attachments, only static routes are supported" (AWS, *How AWS Transit Gateway works*). Each side needs a static route to the other side's ranges, and the reply needs the mirror route on the other hub. AWS's peering example shows exactly that: transit gateway 1 sends `0.0.0.0/0` to the peering, transit gateway 2 sends each of Region 1's VPC ranges back.

AWS still recommends a unique AS number for each peered transit gateway "to take advantage of future route propagation capabilities" ([AWS, *Transit gateway peering attachments*](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-peering.html)); this lab uses 64512 and 64513. Both sit in
the 16-bit range reserved for private use, 64512 to 65534, by Request for Comments (RFC) 6996 ([RFC 6996 §5](https://www.rfc-editor.org/rfc/rfc6996.html#section-5)).

**What static-only costs, and what AWS says about it.** AWS's page doesn't say why a peering carries only
static routes. It does name one consequence: a peering has no equal-cost multipath, "since it neither supports
dynamic routing nor can you configure the same static route against two different targets"
([AWS, *How AWS Transit Gateway works*](https://docs.aws.amazon.com/vpc/latest/tgw/how-transit-gateways-work.html),
"Equal Cost Multipath routing"). The everyday cost is the one this lab makes you pay: every new range on one
side is a static route someone must add on the other, and it stays there until someone removes it.

**Two hubs, four decisions.** A request from `prod1` to `west1` and its reply:

| Packet | Looked up on | In table | Route |
|---|---|---|---|
| request | `hub` | `rt-spokes` (prod's association) | `10.5.0.0/16` to the peering, static |
| request | `hub2` | `tgw-west-rt` (the peering's association) | `10.5.0.0/16` to `vpc-west`, propagated |
| reply | `hub2` | `tgw-west-rt` (`vpc-west`'s association) | `10.1.0.0/16` to the peering, static |
| reply | `hub` | `tgw-rt` (the peering's association) | `10.1.0.0/16` to `vpc-prod`, propagated |

Four tables, two of them chosen by where the peering is associated. A missing line on either hub breaks the flow, and only half of it fails: the request arrives, the reply doesn't.

**The distance is real; this lab's number isn't.** Inter-Region peering "uses the same network infrastructure as VPC peering", and its traffic is encrypted with Advanced Encryption Standard (AES-256) "at the virtual network layer as it travels between Regions" (AWS, *Transit gateway peering attachments*). How long a packet takes between two Regions depends on where they are; AWS's pages give no figure, and neither does this lab. The 40 ms each way in Part 3 is this lab's value, made with Linux's network emulator (netem), so you can see what a delay does, not what `us-west-2` costs.

## Part 1 — Region 2, its own hub

**Why.** A transit gateway serves one Region, and every Region's VPCs attach to the one there. Build `us-west-2` as Region 1 was built: a transit gateway, a route table, a VPC attached and propagating.

```show
title: Two Regions, two hubs, nothing between them yet
text: Step through what Task 1 builds in us-west-2, and why prod1 still can't reach west1.
simplifies: Each VPC router is drawn as part of its VPC's VM; Region 1's other VPCs and the VPN are left out.
stage:
  nodes:
    prod1: {at: [40, 140], kind: host, label: "vpc-prod, us-east-1"}
    hub: {at: [300, 140], label: "tgw, AS 64512"}
    hub2: {at: [640, 140], label: "tgw-west, AS 64513"}
    west1: {at: [900, 140], kind: host, label: "vpc-west, us-west-2"}
  links: [prod1-hub, {hub-hub2: no peering}, {hub2-west1: attachment}]
tables:
  "hub2, tgw-west-rt":
    columns: [destination, target, type]
    rows: []
simulate:
  - caption: "Task 1 creates tgw-west and vpc-west in us-west-2. vpc-west's attachment is associated with tgw-west-rt and propagates its range into it."
    tables: {"hub2, tgw-west-rt": {set: [["10.5.0.0/16", vpc-west, propagated]]}}
  - caption: "prod1 tries west1. rt-spokes on hub has no 10.5.0.0/16; the most specific match is the 10.0.0.0/8 blackhole."
    send: [{path: [prod1, hub], label: "to 10.5.1.10", color: "#e8590c"}]
    ports: {hub:prod1: {text: blackhole, tone: bad}}
```

**Predict.** After Task 1, `tgw-west-rt` holds `10.5.0.0/16`. Will `hub`'s `tgw-rt` learn it too, the way it learned every VPC in Region 1?

**Task 1.** On `ctl`, write a second `provider "aws"` block with `alias = "west"` and `region = "us-west-2"`, pointed at the same lab Application Programming Interface (API). The lab's `lab-provider` helper prints it: the same block that `providers.tf` holds for us-east-1, with the alias and the other Region, so the two can't drift apart. Then write `/root/cloud/west.tf` with Region 2's resources, each with `provider = aws.west`, and apply it.

```bash on:ctl
lab-provider us-west-2 west > /root/cloud/west-provider.tf
cat /root/cloud/west-provider.tf
cat > /root/cloud/west.tf <<'TF'
resource "aws_ec2_transit_gateway" "west" {
  provider                        = aws.west
  amazon_side_asn                 = 64513
  default_route_table_association = "disable"
  default_route_table_propagation = "disable"
  tags                            = { Name = "tgw-west" }
}

resource "aws_ec2_transit_gateway_route_table" "west" {
  provider           = aws.west
  transit_gateway_id = aws_ec2_transit_gateway.west.id
  tags               = { Name = "tgw-west-rt" }
}

resource "aws_vpc" "west" {
  provider   = aws.west
  cidr_block = "10.5.0.0/16"
  tags       = { Name = "vpc-west" }
}

resource "aws_subnet" "west" {
  provider   = aws.west
  vpc_id     = aws_vpc.west.id
  cidr_block = "10.5.1.0/24"
  tags       = { Name = "west" }
}

resource "aws_security_group" "west" {
  provider = aws.west
  name     = "vm-west"
  vpc_id   = aws_vpc.west.id
  ingress {
    from_port   = -1
    to_port     = -1
    protocol    = "icmp"
    cidr_blocks = ["10.0.0.0/8"]
  }
  ingress {
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["10.0.0.0/8"]
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_network_interface" "west1" {
  provider        = aws.west
  subnet_id       = aws_subnet.west.id
  private_ips     = ["10.5.1.10"]
  security_groups = [aws_security_group.west.id]
  tags            = { Name = "west1", "pyite:node" = "west1" }
}

resource "aws_ec2_transit_gateway_vpc_attachment" "west" {
  provider           = aws.west
  transit_gateway_id = aws_ec2_transit_gateway.west.id
  vpc_id             = aws_vpc.west.id
  subnet_ids         = [aws_subnet.west.id]
  tags               = { Name = "vpc-west" }
}

resource "aws_ec2_transit_gateway_route_table_association" "west" {
  provider                       = aws.west
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.west.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.west.id
}

resource "aws_ec2_transit_gateway_route_table_propagation" "west" {
  provider                       = aws.west
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.west.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.west.id
}

resource "aws_route_table" "west" {
  provider = aws.west
  vpc_id   = aws_vpc.west.id
  tags     = { Name = "rt-west" }
  route {
    cidr_block         = "10.0.0.0/8"
    transit_gateway_id = aws_ec2_transit_gateway.west.id
  }
  depends_on = [aws_ec2_transit_gateway_vpc_attachment.west]
}

resource "aws_route_table_association" "west" {
  provider       = aws.west
  subnet_id      = aws_subnet.west.id
  route_table_id = aws_route_table.west.id
}
TF
cd /root/cloud && tofu apply
```

A second provider for the same plugin needs no new `tofu init`. The `depends_on` makes the subnet route wait for the attachment: a VPC route to a transit gateway is only useful once the VPC is attached to it. Then run **hub2's route table** in **Tests** (your interface index and hardware address differ):

```text
10.5.0.0/16 via 10.255.5.0 dev eth1 onlink
10.255.5.0/31 dev eth1 proto kernel scope link src 10.255.5.1
eth2@if5282      UP             aa:c1:ab:6a:8b:10 <BROADCAST,MULTICAST,UP,LOWER_UP>
qdisc noqueue 0: root refcnt 2
```

### What happened

`hub2` has one table, with `vpc-west`'s range and its attachment's own `/31`, and no route on `eth2`, the link toward `hub`: `eth2` belongs to no table yet, because there is no peering. (`ip -br link` doesn't print which table a port belongs to; Task 2's check reads it with `ip -o link show dev eth2`.)

The Predict: no. A propagation puts an attachment's range into tables *of its own transit gateway*. `tgw-rt` belongs to `tgw`, and `vpc-west` is attached to `tgw-west`. Two Regions, two routers, and so far no reason for either to know the other exists. On `hub`, `ip route get 10.5.1.10 vrf rt-spokes` still fails: the best match is the blackhole.

```quiz
question: "Before any peering, how could tgw-rt on hub learn vpc-west's 10.5.0.0/16?"
choices:
  - text: "It can't: a propagation only reaches route tables of the transit gateway the VPC is attached to"
    correct: true
    why: "vpc-west is attached to tgw-west; tgw-rt belongs to tgw. Joining them takes a peering and a static route."
  - text: "With a propagation of vpc-west's attachment into tgw-rt"
    why: "An attachment propagates only into route tables of its own transit gateway."
  - text: "By giving both transit gateways the same AS number"
    why: "AWS recommends different AS numbers for peered transit gateways; neither way makes routes cross."
```

## Part 2 — The peering, one static route each way

**Why.** Join the hubs, then tell each one, by hand, what lies behind the other.

```show
title: A request crosses with one static route; the reply needs the other
text: Step through prod1 to west1 with only Region 1's route, then with both.
simplifies: The VPC routers are drawn as part of their VMs; only the routes this flow uses are in the tables, and the accept step is drawn as done.
stage:
  nodes:
    prod1: {at: [40, 140], kind: host}
    hub: {at: [300, 140], label: tgw}
    hub2: {at: [640, 140], label: tgw-west}
    west1: {at: [900, 140], kind: host}
  links: [prod1-hub, {hub-hub2: peering}, hub2-west1]
tables:
  "hub, rt-spokes":
    columns: [destination, target]
    rows: [["10.0.0.0/8", blackhole]]
  "hub2, tgw-west-rt":
    columns: [destination, target]
    rows: [["10.5.0.0/16", "vpc-west (propagated)"]]
simulate:
  - caption: "The peering is accepted and associated: tgw-rt on hub, tgw-west-rt on hub2. A static 10.5.0.0/16 in rt-spokes beats the 10.0.0.0/8 blackhole: it is longer."
    tables: {"hub, rt-spokes": {set: [["10.5.0.0/16", "peering (static)"], ["10.0.0.0/8", blackhole]]}}
    send: [{path: [prod1, hub, hub2, west1], label: request, color: "#e8590c"}]
  - caption: "west1 answers 10.1.1.10. tgw-west-rt has no route for it: the reply dies on hub2, and prod1 waits."
    send: [{path: [west1, hub2], label: reply, color: "#c2255c"}]
    ports: {hub2:west1: {text: no route, tone: bad}}
  - caption: "A static 10.1.0.0/16 in tgw-west-rt sends the reply across. On hub it arrives in tgw-rt, the peering's table, where prod's range is propagated."
    tables: {"hub2, tgw-west-rt": {set: [["10.1.0.0/16", "peering (static)"], ["10.5.0.0/16", "vpc-west (propagated)"]]}}
    send: [{path: [west1, hub2, hub, prod1], label: reply, color: "#c2255c"}]
    ports: {hub2:west1: null}
```

**Predict.** `rt-spokes` serves dev too, so dev gets the same `10.5.0.0/16`. Will `dev1` reach `west1` after Task 2?

**Task 2.** On `ctl`, write `/root/cloud/peering.tf`: the peering attachment from `tgw`, its accepter in `us-west-2`, an association on each side, and two static routes: `10.5.0.0/16` in `rt-spokes`, `10.1.0.0/16` in `tgw-west-rt`. Apply it.

```bash on:ctl
cat > /root/cloud/peering.tf <<'TF'
resource "aws_ec2_transit_gateway_peering_attachment" "east_west" {
  transit_gateway_id      = aws_ec2_transit_gateway.tgw.id
  peer_region             = "us-west-2"
  peer_transit_gateway_id = aws_ec2_transit_gateway.west.id
  tags                    = { Name = "tgw-east-west" }
}

resource "aws_ec2_transit_gateway_peering_attachment_accepter" "east_west" {
  provider                      = aws.west
  transit_gateway_attachment_id = aws_ec2_transit_gateway_peering_attachment.east_west.id
  tags                          = { Name = "tgw-east-west" }
}

resource "aws_ec2_transit_gateway_route_table_association" "peering_east" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_peering_attachment.east_west.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.main.id
  depends_on                     = [aws_ec2_transit_gateway_peering_attachment_accepter.east_west]
}

resource "aws_ec2_transit_gateway_route_table_association" "peering_west" {
  provider                       = aws.west
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_peering_attachment_accepter.east_west.transit_gateway_attachment_id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.west.id
}

resource "aws_ec2_transit_gateway_route" "spokes_to_west" {
  destination_cidr_block         = "10.5.0.0/16"
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_peering_attachment.east_west.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.spokes.id
  depends_on                     = [aws_ec2_transit_gateway_peering_attachment_accepter.east_west]
}

resource "aws_ec2_transit_gateway_route" "west_to_prod" {
  provider                       = aws.west
  destination_cidr_block         = "10.1.0.0/16"
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_peering_attachment_accepter.east_west.transit_gateway_attachment_id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.west.id
}
TF
cd /root/cloud && tofu apply
```

The accepter is a resource of the *peer's* Region: the provider's documentation says the attachment "must be accepted in the account and Region of the peer Transit Gateway", even within one account. Both sides use the same attachment id. Then run **The peering attachment, as each Region's API sees it (ctl)** and **Both hubs' route tables** (your identifiers, `nhid`, interface index and hardware address differ):

```text
== us-east-1
tgw-attach-24c90b775fecfbf7f peering available tgw-fccb23c7605d14660 -> tgw-a4789df0b62e6ea02
== us-west-2
tgw-attach-24c90b775fecfbf7f peering available tgw-fccb23c7605d14660 -> tgw-a4789df0b62e6ea02
== tgw-rt
10.1.0.0/16 via 10.255.1.0 dev eth1 onlink
10.2.0.0/16 via 10.255.2.0 dev eth2 onlink
10.3.0.0/16 via 10.255.3.0 dev eth3 onlink
10.4.0.0/16 via 10.255.4.0 dev eth4 onlink
10.255.3.0/31 dev eth3 proto kernel scope link src 10.255.3.1
10.255.4.0/31 dev eth4 proto kernel scope link src 10.255.4.1
10.255.100.0/31 dev eth7 proto kernel scope link src 10.255.100.0
169.254.10.0/30 dev vpn0t1 proto kernel scope link src 169.254.10.1
169.254.10.4/30 dev vpn0t2 proto kernel scope link src 169.254.10.5
192.168.10.0/24 nhid 91 proto bgp metric 20
	nexthop via 169.254.10.2 dev vpn0t1 weight 1
	nexthop via 169.254.10.6 dev vpn0t2 weight 1
== rt-spokes
default via 10.255.4.0 dev eth4 onlink
blackhole 10.0.0.0/8
10.3.0.0/16 via 10.255.3.0 dev eth3 onlink
10.5.0.0/16 via 10.255.100.1 dev eth7 onlink
10.255.1.0/31 dev eth1 proto kernel scope link src 10.255.1.1
10.255.2.0/31 dev eth2 proto kernel scope link src 10.255.2.1
blackhole 172.16.0.0/12
blackhole 192.168.0.0/16
192.168.10.0/24 nhid 91 proto bgp metric 20
	nexthop via 169.254.10.2 dev vpn0t1 weight 1
	nexthop via 169.254.10.6 dev vpn0t2 weight 1
eth7@if20107     UP             aa:c1:ab:78:d8:d6 <BROADCAST,MULTICAST,UP,LOWER_UP>
```

The API's view of the attachments, from `ctl`:

```bash on:ctl
cloud-show tgw
```

```text
tgw-attach-c88d272e9512a1c96 vpc vpc-e26b4af8fd948faa9: associated with tgw-rtb-4e26ffbb20e4ab427, tgw-rt; propagates to tgw-rtb-4e26ffbb20e4ab427, tgw-rt, rt-spokes
tgw-attach-e783029f94422f4fc vpc vpc-a3b8094fc9f107650: associated with tgw-rtb-4e26ffbb20e4ab427, tgw-rt; propagates to tgw-rtb-4e26ffbb20e4ab427, tgw-rt
tgw-attach-e92c3a5dc4ee9bbb7 vpc vpc-79d6c044c92a4bf48: associated with tgw-rtb-4e26ffbb20e4ab427, rt-spokes; propagates to tgw-rtb-4e26ffbb20e4ab427, tgw-rt
tgw-attach-8246c59869ea0d69d vpc vpc-1f2694debcda7a495: associated with tgw-rtb-4e26ffbb20e4ab427, rt-spokes; propagates to tgw-rtb-4e26ffbb20e4ab427, tgw-rt
tgw-attach-0653db65aeabefa79 vpn vpn-e3641b5c4c3978e59: associated with tgw-rt; propagates to tgw-rt, rt-spokes
tgw-attach-24c90b775fecfbf7f peering tgw-a4789df0b62e6ea02: associated with tgw-rt; propagates to none
```

The unnamed `tgw-rtb-…` next to each VPC attachment is the simulator's: it keeps a default route table although the lab's code disables default route table association, while in AWS [each VPC or Virtual Private Network (VPN) attachment is associated with a single route table](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-transit-gateways.html). The peering attachment is associated with `tgw-rt` and propagates to nothing, as Task 2 set it.

### What happened

The peering link, `eth7`, sits in `tgw-rt`'s Virtual Routing and Forwarding (VRF) table because that is where the east side associated the peering: arrivals from Region 2 are looked up there, where every Region 1 VPC is propagated. The route for `10.5.0.0/16` sits in `rt-spokes` because that is where prod's packets are looked up; a VRF route that leaves through another VRF's port is how this lab draws one table reaching an attachment associated with another.

The Predict: no. `dev1`'s request crosses, since `rt-spokes` serves dev too, but `tgw-west-rt` has a route back to `10.1.0.0/16` only, so `west1`'s reply to `10.2.1.10` dies on `hub2`. With static routes, each side's list *is* the policy, and the narrower side wins.

If you run **prod1 traces to west1** in **Tests**, it stops at `*` after `hub2`. The plain `traceroute` sends User Datagram Protocol (UDP) probes to unlikely ports and waits for the destination's "port unreachable" reply ([traceroute(8)](https://man7.org/linux/man-pages/man8/traceroute.8.html)). `west1`'s security group allows only Internet Control Message Protocol (ICMP) and Transmission Control Protocol (TCP) port 80, and a security group has allow rules only, so anything else is dropped ([AWS: Security group rules](https://docs.aws.amazon.com/vpc/latest/userguide/security-group-rules.html)). `traceroute -I` (ICMP probes) or `traceroute -T -p 80` (TCP probes to port 80) reaches `10.5.1.10`.

```quiz
question: "Pellmoor adds vpc-west2 (10.6.0.0/16) in us-west-2, attached to tgw-west and propagating into tgw-west-rt. What else must change for prod1 to reach it?"
choices:
  - text: "A static route for 10.6.0.0/16 to the peering in rt-spokes on tgw"
    correct: true
    why: "Nothing propagates over a peering. tgw-west-rt already sends 10.1.0.0/16 back and learns 10.6.0.0/16 by propagation."
  - text: "Nothing: the peering propagates the new range"
    why: "Only static routes are supported on peering attachments."
  - text: "A second peering attachment for the new VPC"
    why: "One peering joins two transit gateways; any VPC attached on either side can use it, if the routes say so."
```

## Part 3 — A delay on the link between the hubs

**Why.** Two Regions are far apart, and everything that crosses between them pays the distance twice per round trip. See what that does with a delay you choose.

```show
title: One delay per direction, two per round trip
text: Step through one ping from prod1 to west1 with 40 ms on each end of the peering link.
simplifies: The delay is this lab's netem value on two Linux ports, not a measurement of any Region pair; the VPC routers are left out.
stage:
  nodes:
    prod1: {at: [40, 140], kind: host}
    hub: {at: [300, 140], label: tgw}
    hub2: {at: [640, 140], label: tgw-west}
    west1: {at: [900, 140], kind: host}
  links: [prod1-hub, {hub-hub2: peering}, hub2-west1]
start:
  ports: {hub:hub2: {text: netem 40 ms, tone: warn}, hub2:hub: {text: netem 40 ms, tone: warn}}
simulate:
  - caption: "The echo request waits 40 ms in hub's eth7 queue before it crosses to hub2."
    send: [{path: [prod1, hub, hub2, west1], label: "echo request", color: "#e8590c"}]
  - caption: "The echo reply waits 40 ms in hub2's eth2 queue on the way back."
    send: [{path: [west1, hub2, hub, prod1], label: "echo reply", color: "#c2255c"}]
  - caption: "ping prints a round trip a little over 80 ms: both directions' delays, plus the lab's own fraction of a millisecond."
```

**Predict.** You set 40 ms on `hub`'s `eth7` only. What round trip will `ping` show? And with 40 ms on both ends?

**Task 3.** Put a delay of 40 ms (this lab's value) on both ends of the peering link: on `hub`, `eth7`; on `hub2`, `eth2`. Then run **prod1 pings west1 ten times** in **Tests** (your times differ).

```bash on:hub
tc qdisc replace dev eth7 root netem delay 40ms
```

```bash on:hub2
tc qdisc replace dev eth2 root netem delay 40ms
```

```text
PING 10.5.1.10 (10.5.1.10) 56(84) bytes of data.
64 bytes from 10.5.1.10: icmp_seq=1 ttl=60 time=93.6 ms
64 bytes from 10.5.1.10: icmp_seq=2 ttl=60 time=80.4 ms
64 bytes from 10.5.1.10: icmp_seq=3 ttl=60 time=82.8 ms
64 bytes from 10.5.1.10: icmp_seq=4 ttl=60 time=87.4 ms
64 bytes from 10.5.1.10: icmp_seq=5 ttl=60 time=88.8 ms
64 bytes from 10.5.1.10: icmp_seq=6 ttl=60 time=80.4 ms
64 bytes from 10.5.1.10: icmp_seq=7 ttl=60 time=97.0 ms
64 bytes from 10.5.1.10: icmp_seq=8 ttl=60 time=82.2 ms
64 bytes from 10.5.1.10: icmp_seq=9 ttl=60 time=94.1 ms
64 bytes from 10.5.1.10: icmp_seq=10 ttl=60 time=80.4 ms

--- 10.5.1.10 ping statistics ---
10 packets transmitted, 10 received, 0% packet loss, time 2716ms
rtt min/avg/max/mdev = 80.382/86.704/96.982/6.059 ms
```

### What happened

A queueing discipline (qdisc) sits on what a port *sends*: netem's own example adds delay "to all packets going out on device eth0". So each end delays one direction. The Predict: with `eth7` alone, about 40 ms, the request's delay only; with both, about 80 ms.

Every exchange between Regions pays that sum: a Transmission Control Protocol (TCP) connection's three-way handshake costs a round trip before the client sends any data, and a chatty application that asks its database a hundred questions one at a time waits a hundred. The peering itself changed nothing about routing; the delay only shows why designs keep a service and the data it reads in the same Region, and cross between Regions in fewer, larger exchanges.

```quiz
question: "You take the delay off hub's eth7 and leave 40 ms on hub2's eth2. What round trip does prod1's ping to west1 show?"
choices:
  - text: "About 40 ms: only the reply, sent by hub2, waits"
    correct: true
    why: "netem delays what a port sends. The request leaves hub's eth7 at once; the reply waits in hub2's eth2."
  - text: "About 80 ms, because the link is still delayed"
    why: "Only one direction is: the other end's queue is empty."
  - text: "Under a millisecond: a delay on one end doesn't count"
    why: "It counts once per round trip, in the direction that end sends."
```

```show
title: "prod1's pings on the peering link, live"
text: "Live, after Task 3: press Live, then run the test \"prod1 pings west1 ten times\". Each echo request leaves hub's eth7 about 40 ms after it reached hub, and each reply arrives about 40 ms after west1 sent it: the gap between a request's dot and its reply's dot is the round trip."
live:
  link: hub:eth7
  filter: ICMP
  label: ICMP
  color: "#e8590c"
  after: 3
```

### Measure it: one request at a time across the Regions

A round trip is one number; what an application feels is that number times the round trips it waits for. Open **Experiments → Runs**. The lever sets the delay on both ends of the peering link at once (the same netem command as Task 3, on `hub`'s `eth7` and `hub2`'s `eth2`); it starts at Task 3's 40 ms. Press **Run**: `prod1` pings `west1` three times, then fetches `west1`'s page 20 times, one request after the other, each on a new TCP connection. The tiles show the average round trip, the time all 20 requests took, and the time one took. Pin the run, set the delay to 0 ms, run again, then try 100 ms.

Read the two tiles side by side. Each `curl` waits for the handshake (one round trip) and then for the answer to its request (a second one), so one request takes about two round trips, and 20 requests made one after the other take 20 times that. That is the arithmetic behind keeping a chatty service and its data in one Region: the delay is paid per exchange, not per byte.

<details class="deeper"><summary>Going deeper: why AWS asks for a different ASN on each peered transit gateway</summary>

Every transit gateway has a private Autonomous System Number (ASN), used on its BGP sessions with VPNs and Direct Connect gateways. A peering carries no BGP today: both ends take static routes only (AWS, *How AWS Transit Gateway works*). AWS still says: "We recommend using unique ASNs for each peered transit gateway to take advantage of future route propagation capabilities" (AWS, *Transit gateway peering attachments*). AWS doesn't say more, but BGP's own loop prevention shows why it matters: a BGP speaker treats a route whose AS path already holds its own AS as a loop and doesn't use it (Request for Comments (RFC) 4271 §9.1.2). If both hubs had 64512 and one day exchanged routes by BGP, each would discard what the other had learned. That is why `west.tf` gives `tgw-west` AS 64513 although the routes between the hubs are static today.

</details>

## The real cloud against what we built

| | AWS | Azure | Google Cloud | This lab |
|---|---|---|---|---|
| a hub's scope | a transit gateway is Regional; one per Region, peered | a hub virtual network "is a regional resource", one per region; Virtual Wide Area Network (WAN) hubs are per region too | a Network Connectivity Center (NCC) hub "is a global resource"; VPC networks are global, subnets regional | `hub`, `hub2` |
| joining two Regions | a peering attachment, accepted by the peer | Standard Virtual WAN: "All hubs are connected in full mesh"; or global virtual network peering | nothing to join inside one VPC network | the `hub`–`hub2` link |
| routes across | static only, both directions | learned by the hub routers | the VPC network's own routes | `rt-spokes`, `tgw-west-rt` |
| on the wire between Regions | AWS's network, AES-256 encrypted at the virtual network layer | "the Microsoft backbone" | (not covered here) | a veth pair with netem |

## Summary

- A transit gateway serves one Region, so a second Region needs its own, and a propagation reaches only the route tables of the transit gateway the VPC is attached to.
- You built the second Region's hub and joined the two with a peering attachment, which the peer's side has to accept.
- A peering attachment carries static routes only, so each side needs a static route to the other side's ranges.
- On each hub, the table associated with the peering decides where traffic arriving over it goes.
- Prod reached the new VPC and dev did not, because the second hub had a return route for prod's range only: the static list is the policy.
- The more specific static route to the new VPC won over the blackhole for 10.0.0.0/8.
- You put 40 ms, this lab's own value, on each end of the link and saw round trips of a little over 80 ms, because each end delays only what it sends.
- An application that makes many small exchanges in turn pays the round trip for every one of them.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Peering attachment | the attachment that joins two transit gateways | Concepts for this lab |
| Accepter transit gateway | the peer transit gateway, whose owner must accept the request | Concepts for this lab |
| Static route | the only kind of route a peering attachment supports | Concepts for this lab |
| Return route | the route on the other hub that carries the reply back | Part 2 |
| Aliased provider | a second provider block in OpenTofu, here for the second Region | Part 1 |
| netem | Linux's network emulator, which adds a delay to what a port sends | Part 3 |
| Queueing discipline (qdisc) | the queue that packets pass when a port sends them | Part 3 |
| Round trip | the time for a request and its reply, both directions' delays together | Part 3 |

## Verify

```console
labctl check cloud-transit-hub-inter-region-peering
```

## Security lens

- **The static list is the policy.** `tgw-west-rt` sends only `10.1.0.0/16` back, and that alone keeps dev and shared out of Region 2. A wider route (`10.0.0.0/8`) would let every Region 1 VPC in. Review `ip route show vrf tgw-west-rt` on `hub2` like a firewall rule set.
- **Accept only what you expect.** A peering request names your transit gateway and waits for you. Accept requests only from transit gateways and accounts you know, and check `cloud-show tgw` for attachments you didn't make.
- **Name resolution doesn't follow.** AWS notes that peering does not support resolving names to private addresses through the Route 53 Resolver in another Region. Plan Domain Name System (DNS) for both Regions before an application depends on it.

## Further consideration

1. The east side associated the peering with `tgw-rt`, the table that knows every Region 1 VPC. What would change if it were associated with `rt-spokes` instead, for `west1`'s replies to `prod1`?
2. AWS's own peering example sends `0.0.0.0/0` from transit gateway 1 to the peering. In this series `rt-spokes` already has a default route to `vpc-egress`. If Region 2 had no Network Address Translation (NAT) gateway of its own, how would you send `west1`'s Internet traffic through Region 1's, and which tables would need a route?

## Reference

- [AWS, *Transit gateway peering attachments in AWS Transit Gateway*](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-peering.html): intra- and inter-Region peering, the accepter, a static route to the peering attachment, unique AS numbers, no cross-Region Route 53 Resolver name resolution, AES-256 encryption between Regions (Introduction, Concepts, Part 2, Security lens, comparison)
- [AWS, *How AWS Transit Gateway works*](https://docs.aws.amazon.com/vpc/latest/tgw/how-transit-gateways-work.html): a Regional virtual router, only static routes on peering attachments, routes for peering attachments, the peered transit gateways example (Introduction, Scenario, Concepts, Further consideration)
- Terraform AWS provider, [`aws_ec2_transit_gateway_peering_attachment`](https://github.com/hashicorp/terraform-provider-aws/blob/main/website/docs/r/ec2_transit_gateway_peering_attachment.html.markdown): `peer_region`, `peer_transit_gateway_id`, two aliased providers, acceptance in the peer's Region (Parts 1 and 2)
- Microsoft Learn, [*Azure Virtual WAN overview*](https://learn.microsoft.com/en-us/azure/virtual-wan/virtual-wan-about): hubs per region, full mesh between hubs in a Standard virtual WAN (comparison)
- Microsoft Learn, [*Azure Virtual Network peering*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-network-peering-overview): global virtual network peering across regions, traffic on the Microsoft backbone (comparison)
- Azure Architecture Center, [*Hub-spoke network topology in Azure*](https://learn.microsoft.com/en-us/azure/architecture/networking/architecture/hub-spoke): a hub is a regional resource, one hub per region (comparison)
- [RFC 4271 §9.1.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2): a route whose AS path holds the router's own AS is not used (Going deeper)
- [tc-netem(8)](https://man7.org/linux/man-pages/man8/tc-netem.8.html): netem's delay on packets going out of a device (Part 3)
- [RFC 9293 §3.5](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.5): TCP's three-way handshake (Part 3)
- Google Cloud, [*VPC networks*](https://docs.cloud.google.com/vpc/docs/vpc): VPC networks are global, subnets regional (comparison)
- Google Cloud, [*Network Connectivity Center overview*](https://docs.cloud.google.com/network-connectivity/docs/network-connectivity-center/concepts/overview): a global hub with spokes from several regions (comparison)
- RFC 6996, [*Autonomous System (AS) Reservation for Private Use*](https://www.rfc-editor.org/rfc/rfc6996.html), J. Mitchell, July 2013, §5: the private-use range 64512 to 65534 (Concepts)
- AWS What's New, [*AWS Transit Gateway now supports Inter-Region Peering*](https://aws.amazon.com/about-aws/whats-new/2019/12/aws-transit-gateway-supports-inter-region-peering/), December 3, 2019; [*Introducing AWS Transit Gateway*](https://aws.amazon.com/about-aws/whats-new/2018/11/introducing-aws-transit-gateway/), November 26, 2018 (Introduction)
- AWS, [*How AWS Transit Gateway works*](https://docs.aws.amazon.com/vpc/latest/tgw/how-transit-gateways-work.html), "Equal Cost Multipath routing": no ECMP over a peering (Concepts)
