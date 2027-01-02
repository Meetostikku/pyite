# Two VPCs with the same range, joined through private NAT gateways

## Introduction

**Where the module stands.** `cloud-design-primer` told this module's story: one Virtual Private Cloud (VPC)
grows into many, and the address ranges are the one decision that can't be redone (its Part 3).
`address-plan` wrote the plan as code so that no new range overlaps; this lab deals with two that already do.

**The problem it solves.** Two networks that use the same range can't be joined by routing alone: a router can't
tell which of them an address belongs to. Renumbering one of them is the permanent fix, but it changes everything that knows the old addresses.
The design in this lab leaves both ranges as they are and translates addresses at the edge of each overlapping
VPC, so that everything outside it sees only addresses from the plan.

**Where it came from: an old problem, foreseen.** The document that set aside the private ranges, Request for Comments (RFC) 1918, warned in 1996 that "companies tend to merge", and that hosts whose addresses are then no longer unique would need renumbering ([RFC 1918 §4](https://www.rfc-editor.org/rfc/rfc1918.html#section-4)).

Network Address Translation (NAT) is slightly older: K. Egevang of Cray Communications and P. Francis of NTT described it in May 1994, for the Internet Protocol (IP), in a document that opens with "The two most compelling problems facing the IP Internet are IP address depletion and scaling in routing". They offered NAT as a way to hold down demand for addresses until long-term solutions were ready. Its huge advantage, they wrote, was that it could be installed incrementally, without changes to hosts or routers; its disadvantage was taking away the end-to-end significance of an IP address, made up for with increased state in the network ([RFC 1631 §1](https://www.rfc-editor.org/rfc/rfc1631.html#section-1)).

Their conclusions list what makes NAT "inappropriate as a long term solution", among them that it breaks certain applications and hides the identity of hosts ([RFC 1631](https://www.rfc-editor.org/rfc/rfc1631.html)). Its successor, RFC 3022, is from January 2001, by Pyda Srisuresh and Kjeld Egevang ([RFC 3022](https://www.rfc-editor.org/rfc/rfc3022.html)).

**Where this lab fits.** This is the fourth lab of the `zones` series, after `ipv6-dual-stack`, whose solution it
starts from. It joins two overlapping VPCs to `vpc-prod` through a transit gateway and two private NAT gateways.
`overlay-hosts`, the last lab of the series, comes next.

## Scenario

Halden Outfitters bought two web shops last year. Each came with its own Amazon Web Services (AWS) VPC, `vpc-x` and `vpc-y`, and both teams had picked `10.0.0.0/16`, down to the same address for the virtual machine (VM) of their order service, `10.0.1.10`. Both order services must now call the product catalog, a web server on `web1` in `vpc-prod` that answers the Hypertext Transfer Protocol (HTTP).

Renumbering either shop means a change window for every application, firewall rule and partner that knows its addresses, so for now the two VPCs keep their range. Your job: join them to `vpc-prod` anyway, through a transit gateway and two private NAT gateways, without ever routing `10.0.0.0/16` between VPCs.

The address plan from `cloud-design-zones-address-plan` already holds the two replacement ranges, `vpc-x-routable` `10.39.1.0/24` and `vpc-y-routable` `10.39.2.0/24`.

| Node | Role | Addresses |
|---|---|---|
| `ctl` | you: OpenTofu in `/root/cloud`, `cloud-show`, which prints what the cloud holds | `10.250.0.10` on the provider's control network |
| `vmx` | the order service in `vpc-x` (`10.0.0.0/16`), subnet `vpc-x-app` `10.0.1.0/24` | `10.0.1.10`, gateway `10.0.1.1` |
| `vmy` | the order service in `vpc-y` (`10.0.0.0/16`), subnet `vpc-y-app` `10.0.1.0/24` | `10.0.1.10`, gateway `10.0.1.1` |
| `rx`, `ry` | the VPC routers of `vpc-x` and `vpc-y`, run by the cloud | `eth1` toward the VM, `eth2` toward the NAT gateway, `eth3` the transit gateway attachment (`10.255.2.0`, `10.255.3.0`) |
| `natx`, `naty` | the private NAT gateways you create, as the cloud runs them | `10.39.1.10`, `10.39.2.10` (this lab's values) |
| `hub` | the transit gateway `tgw`; each of its route tables is a Virtual Routing and Forwarding (VRF) table | `eth1` `10.255.1.1` (`vpc-prod`), `eth2` `10.255.2.1` (`vpc-x`), `eth3` `10.255.3.1` (`vpc-y`) |
| `vrouter` | `vpc-prod`'s VPC router (`10.32.0.0/16`) | `eth6` `10.255.1.0`, the attachment |
| `web1` | the catalog, serves `hello from web1` on port 80 | `10.32.0.10` in `a-private` (`us-east-1a`) |

## Before you start

- `cloud-design-zones-ipv6-dual-stack`: the series' earlier steps; this lab starts with their solutions applied, including the address plan's two routable ranges.
- `cloud-design-primer`, Part 3: the address plan, and why an overlap found late is so expensive.
- `cloud-hybrid-dc-vpn-two-tunnels`: a transit gateway route table, associations and propagation, if they are new to you.

## Concepts for this lab

**Routable and non-routable ranges.** AWS describes this design in the VPC User Guide's *NAT gateway use cases*. It starts with the IP addresses: an IP management team first decides "which address ranges can overlap (non-routable address ranges) and which can't (routable address ranges)".

Every VPC keeps its original range, which is non-routable, and gets a routable range of its own as well. Nothing outside a VPC ever learns its non-routable range; everything outside talks only to routable addresses.

Here `10.0.0.0/16` is non-routable in both shops, and `10.39.1.0/24` and `10.39.2.0/24` are the routable ranges. `vpc-prod`'s `10.32.0.0/16` was planned from the start, so it overlaps nothing and is routable as it is.

**What it buys us, and the trade-off.** Renumbering an acquired VPC into the corporate address plan is the permanent fix, but it means changing every application and partner that knows the old addresses. Private NAT buys immediate connectivity with zero changes inside the overlapping VMs.

The trade-off is real: you pay an hourly and per-gigabyte NAT gateway charge, connections must be started from the VPC that contains the NAT gateway, destination logs lose the original VM's address, and each NAT gateway IPv4 address tops out at 55,000 simultaneous connections to a single destination IP, port and protocol (AWS allows up to 8 IPv4 addresses per NAT gateway to raise that ceiling; AWS, *NAT gateway basics*).

**A second range on a VPC.** An AWS VPC can hold more than one IPv4 range: the first one, given when the VPC was made, and secondary ranges associated later (`aws_vpc_ipv4_cidr_block_association`). Every range is local to the VPC: each route table of the VPC has a local route for each of them. A subnet takes its range from any one of them, so a subnet can fill the new routable range while the VMs stay where they are.

<details class="deeper"><summary>Going deeper: when AWS added secondary ranges</summary>

AWS added secondary ranges on August 29, 2017, so that customers could grow a VPC later instead of giving it more private IPv4 space than it needed on day one ([AWS, 2017](https://aws.amazon.com/about-aws/whats-new/2017/08/amazon-virtual-private-cloud-vpc-now-allows-customers-to-expand-their-existing-vpcs/)).

</details>

**A private NAT gateway.** A NAT gateway rewrites the source of what it forwards.

AWS offers two kinds. A *public* NAT gateway needs an Elastic IP address and is meant for the Internet. A *private* one is for "other VPCs or your on-premises network": "You can't associate an Elastic IP address with a private NAT gateway", and if its traffic is routed to an internet gateway, "the internet gateway drops the traffic". AWS lists connecting overlapping networks as one use of a private NAT gateway ([AWS, *NAT gateways*](https://docs.aws.amazon.com/vpc/latest/userguide/vpc-nat-gateway.html); [AWS, *NAT gateway use cases*](https://docs.aws.amazon.com/vpc/latest/userguide/nat-gateway-scenarios.html)).

A private NAT gateway "gets its IP address from its subnet". Traffic through it "will come from the private IP address of the private NAT gateway", and replies are translated back to the original source. AWS adds: "Connections must always be initiated from within the VPC containing the NAT gateway."

Every VM behind it shares its one address; in this lab, the Linux `masquerade` that plays the NAT gateway tells their connections apart by source port, and changes a port when two connections would otherwise look the same.

<details class="deeper"><summary>Going deeper: when the private NAT gateway arrived</summary>

The private kind of NAT gateway dates from June 10, 2021, when AWS announced that NAT gateways could be created in a VPC without an internet gateway, for customers who use them only for private communication with other VPCs or on-premises networks ([AWS, 2021](https://aws.amazon.com/about-aws/whats-new/2021/06/aws-removes-nat-gateways-dependence-on-internet-gateway-for-private-communications/)).

</details>

**What a transit gateway does with two equal ranges.** When a VPC attachment propagates to a transit gateway route table, "the CIDR blocks of the VPC" (its Classless Inter-Domain Routing ranges, all of them) are installed there.

A router's forwarding table maps one destination prefix to one next hop (or spreads traffic across equal-cost paths to the *same* destination); two independent VPCs sharing 10.0.0.0/16 are different networks, so forwarding between them by destination address is impossible.

AWS is explicit about the clash: "A transit gateway doesn't support routing between VPCs with identical CIDRs", and when a newly attached VPC's range is identical to an attached VPC's, "the routes for the newly attached VPC aren't propagated" ([*Amazon VPC attachments in AWS Transit Gateway*](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-vpc-attachments.html)).

So the design turns propagation off for the overlapping VPCs and gives the transit gateway static routes for their routable ranges instead. A static route also "has the higher priority" over a propagated route for the same destination ([*How AWS Transit Gateway works*](https://docs.aws.amazon.com/vpc/latest/tgw/how-transit-gateways-work.html)).

**Every hop has its own route table.** AWS's own example for overlapping networks uses a separate route table for the non-routable subnet (with a route to the private NAT gateway) and for the routable subnet (with a route to the transit gateway), so each hop has its own route. A packet from `vmx` to `web1` is looked up five times, and each lookup needs its own route:

| Hop | Where | Route table | Route that matches |
|---|---|---|---|
| 1 | `rx`, from `vmx` | `vpc-x-app`, the app subnet's | `10.32.0.0/16` to `natx` |
| 2 | `natx` | (no table: it translates) | source `10.0.1.10` becomes `10.39.1.10` |
| 3 | `rx`, from `natx` | `vpc-x-routable`, the NAT gateway's subnet's | `10.32.0.0/16` to the transit gateway |
| 4 | `hub` | `tgw-rt`, the attachment's | `10.32.0.0/16` propagated from `vpc-prod` |
| 5 | `vrouter` | `vpc-prod`'s local route | `web1`, if its security group allows `10.39.1.10` |

The reply needs the mirror image: `vpc-prod`'s route table sends `10.39.1.0/24` to the transit gateway, `tgw-rt` has the static route `10.39.1.0/24` to `vpc-x`'s attachment, `rx` delivers it to `natx` (its local route), and `natx` translates the destination back to `10.0.1.10`.

**Our version of AWS's example.** In AWS's example, VPC A reaches services in VPC B, *which overlaps too*: VPC B puts an Application Load Balancer in its routable subnet, and the load balancer forwards to the instances in the non-routable subnet. Here the destination, `vpc-prod`, overlaps nothing, so `web1` is reached at its own address and no load balancer is needed.

**What the lab simplifies.** Each VPC router, NAT gateway and the transit gateway is a lab node that cloudsync programs from what the cloud's Application Programming Interface (API) holds.

The lab's API ([moto](https://docs.getmoto.org/en/latest/index.html), a mock of the AWS API) gives a new NAT gateway a random address outside its subnet, so the lab's map places `natx` and `naty` at the tenth address of their subnets, where AWS would have picked an address from the subnet itself: `cloud-show nat` prints moto's address, the nodes use `10.39.1.10` and `10.39.2.10`.

## Part 1 — A routable range and a private NAT gateway

**Why.** `vmx`'s address can't leave `vpc-x`: anything outside that routed `10.0.0.0/16` back would not know which of the two shops to send it to. It needs a second address that nobody else has, and it needs to use it without being renumbered.

**How.** Four pieces, all in `vpc-x` (and the same in `vpc-y`):

1. Associate the routable range `10.39.1.0/24` with the VPC, from the address plan's output `module.plan.vpcs["vpc-x-routable"]`.
2. Make a subnet from it, `vpc-x-routable`, in `us-east-1a`.
3. Create a private NAT gateway, Name tag `natx`, in that subnet.
4. Give the app subnet a route table of its own, `vpc-x-app`, that sends `vpc-prod`'s range to the NAT gateway. Only that range: everything else `vmx` does stays as it was.

To follow it, one packet is enough: the first one of a Transmission Control Protocol (TCP) connection, its Synchronize (SYN).

```show
title: The first half of the path
text: Step through vmx's first packet to web1 after Task 1.
simplifies: One TCP SYN is followed; vpc-y, the second zone and the security groups are left out. The transit gateway exists in the lab but has no route table association yet.
stage:
  nodes:
    vmx: {at: [40, 160], kind: host, label: "10.0.1.10"}
    rx: {at: [260, 160], kind: router, label: "VPC router vpc-x"}
    natx: {at: [260, 40], kind: gateway, label: "private NAT gateway"}
    hub: {at: [500, 160], kind: router, label: "transit gateway"}
    vrouter: {at: [720, 160], kind: router, label: "VPC router vpc-prod"}
    web1: {at: [930, 160], kind: host, label: "10.32.0.10"}
  links: [vmx-rx, rx-natx, rx-hub, hub-vrouter, vrouter-web1]
tables:
  "rx: route tables":
    columns: [subnet's table, destination, target]
    rows:
      - ["vpc-x-app", "10.32.0.0/16", "natx"]
      - ["vpc-x-routable (main)", "-", "-"]
simulate:
  - caption: "vmx opens a connection to web1. rx looks up the app subnet's table, vpc-x-app: 10.32.0.0/16 goes to natx."
    send: [{path: [vmx, rx, natx], label: "10.0.1.10 > 10.32.0.10", color: "#1c7ed6"}]
  - caption: "natx rewrites the source to its own address, 10.39.1.10, picks a source port, notes the pair, and sends the packet back to its subnet's router."
    send: [{from: natx, to: rx, label: "10.39.1.10 > 10.32.0.10", color: "#2b8a3e"}]
  - caption: "This time rx uses the NAT gateway's subnet's table. With no table of its own, that is vpc-x's main route table, which has only the local routes: the packet is dropped."
    send: [{from: rx, to: hub, label: "10.39.1.10 > 10.32.0.10", color: "#2b8a3e", drop: "no route"}]
```

**Predict.** After Task 1, `vmx` fetches `http://10.32.0.10/`. How far does the request get, and which source address does it have at each node it reaches?

**Task 1.** On `ctl`, write `/root/cloud/overlap.tf` with the routable range, subnet, private NAT gateway and app route table for both VPCs, and apply it.

```bash on:ctl
cat > /root/cloud/overlap.tf <<'TF'
# vpc-x and vpc-y keep 10.0.0.0/16 (non-routable: it overlaps). Each also gets a routable range from the address
# plan, which nothing else uses, and a private NAT gateway there that every connection out of the VPC leaves from.
locals {
  routable = { x = module.plan.vpcs["vpc-x-routable"], y = module.plan.vpcs["vpc-y-routable"] }
}

resource "aws_vpc_ipv4_cidr_block_association" "routable" {
  for_each   = local.routable
  vpc_id     = aws_vpc.legacy[each.key].id
  cidr_block = each.value
}

resource "aws_subnet" "routable" {
  for_each          = local.routable
  vpc_id            = aws_vpc_ipv4_cidr_block_association.routable[each.key].vpc_id
  cidr_block        = aws_vpc_ipv4_cidr_block_association.routable[each.key].cidr_block
  availability_zone = "us-east-1a"
  tags              = { Name = "${local.legacy[each.key]}-routable" }
}

# private: no Elastic IP address, never toward an internet gateway; it takes its address from its subnet
resource "aws_nat_gateway" "private" {
  for_each          = local.routable
  connectivity_type = "private"
  subnet_id         = aws_subnet.routable[each.key].id
  tags              = { Name = "nat${each.key}" }
}

# the app subnet's own route table: vpc-prod's range through the NAT gateway (the VPC's own ranges stay local)
resource "aws_route_table" "legacy_app" {
  for_each = local.legacy
  vpc_id   = aws_vpc.legacy[each.key].id
  tags     = { Name = "${each.value}-app" }
}

resource "aws_route" "app_to_prod" {
  for_each               = local.legacy
  route_table_id         = aws_route_table.legacy_app[each.key].id
  destination_cidr_block = aws_vpc.prod.cidr_block
  nat_gateway_id         = aws_nat_gateway.private[each.key].id
}

resource "aws_route_table_association" "legacy_app" {
  for_each       = local.legacy
  subnet_id      = aws_subnet.legacy[each.key].id
  route_table_id = aws_route_table.legacy_app[each.key].id
}
TF
cd /root/cloud && tofu apply -auto-approve -input=false -no-color
```

Look at what the API now holds, and at what cloudsync built on `natx`:

```bash on:ctl
cloud-show vpcs | sed -n '/^vpc-x /,/^vpc-y /p'
cloud-show nat
```

```bash on:natx
ip -br -4 addr show eth1
nft list table ip natgw
```

Then try it: start a capture on `natx`'s port, and within 15 seconds fetch the page from `vmx`:

```bash on:natx
timeout 15 tcpdump -lnni eth1 -c 4 tcp port 80
```

```bash on:vmx
curl -s -m 3 http://10.32.0.10/; echo "curl exit $?"
```

```text
vpc-x vpc-92a516099acbecb35: 10.0.0.0/16 10.39.1.0/24
  subnet vpc-x-app 10.0.1.0/24 in us-east-1a, 250 addresses free
    interface vmx 10.0.1.10
  subnet vpc-x-routable 10.39.1.0/24 in us-east-1a, 250 addresses free
    interface eni-f0cdc1b66204dd7cd 10.251.237.19
vpc-y vpc-52b752bbafb481435: 10.0.0.0/16 10.39.2.0/24
natgw-b nat-03217df08dd617026 public available in subnet-375d8219a88e866be: 10.24.103.229 (public 198.51.100.128)
natgw-a nat-0ff32d5d77401b151 public available in subnet-4d90735ee6c0ca0cc: 10.57.11.171 (public 198.51.100.129)
naty nat-74fe2964efd92d1b0 private available in subnet-c1426077ab52142ce: 10.108.249.106
natx nat-a90fe03cce72cdb23 private available in subnet-eef51cb1ef22af675: 10.251.237.19
eth1@if46009     UP             10.39.1.10/24 
		oifname "eth1" ip saddr != 10.39.1.10 counter packets 11 bytes 660 masquerade comment "source NAT to the NAT gateway's own address"
...
05:38:26.328435 IP 10.0.1.10.46484 > 10.32.0.10.80: Flags [S], seq 4076567241, win 64240, options [mss 1460,sackOK,TS val 3763494865 ecr 0,nop,wscale 7], length 0
05:38:26.328489 IP 10.39.1.10.46484 > 10.32.0.10.80: Flags [S], seq 4076567241, win 64240, options [mss 1460,sackOK,TS val 3763494865 ecr 0,nop,wscale 7], length 0
...
curl exit 28
```

### What happened

The VPC now has two ranges, and both are local in every route table it has.

The Predict: the SYN reached `natx` from `10.0.1.10` and left it from `10.39.1.10`, the same packet with a new source; then `rx` dropped it, because the NAT gateway's subnet still uses `vpc-x`'s main route table, which knows nothing outside the VPC. `curl` waits and gives up.

The `masquerade` counter is `natx`'s translation table at work: it changes any source except its own. The two lines of the capture keep the same source port: `natx`'s masquerade changes a port only when two connections would otherwise clash, which is how many VMs can share one address.

`cloud-show vpcs` lists the NAT gateway's own network interface in its subnet, and `cloud-show nat` its address; both show moto's random address, not `10.39.1.10` (see Concepts): on AWS it would be an address of the subnet.

```quiz
question: "Why does the app subnet get a route table of its own, instead of a route to the NAT gateway in vpc-x's main route table?"
choices:
  - text: "The NAT gateway's subnet uses the main table too; a route to the NAT gateway there would send the NAT gateway's own translated packets back to itself"
    correct: true
    why: "Each subnet needs a different next hop for the same destination: the app subnet the NAT gateway, the routable subnet (in Task 2) the transit gateway. That takes two tables."
  - text: "A main route table can't have a route to a NAT gateway"
    why: "It can. The problem is that every subnet without an association would follow it."
  - text: "AWS requires every subnet to have an explicit association"
    why: "A subnet without one uses the main route table; that is the default."
```

## Part 2 — A transit gateway that never learns 10.0.0.0/16

**Why.** The translated packet needs a way from `vpc-x` to `vpc-prod` and back. A transit gateway joins many VPCs through one route table, but the usual way to fill that table, propagation, would put `10.0.0.0/16` in it from both shops. AWS's design says: "Be sure to disable route propagation. When you attach each VPC to the transit gateway, use the routable address range of the VPC."

**How.** One transit gateway, `tgw`, with its own route table `tgw-rt` and no default association or propagation:

| What | `vpc-prod` | `vpc-x` | `vpc-y` |
|---|---|---|---|
| attachment subnets | `a-private`, `b-private` (one per zone) | `vpc-x-routable` | `vpc-y-routable` |
| associated with | `tgw-rt` | `tgw-rt` | `tgw-rt` |
| propagates to `tgw-rt` | yes: `10.32.0.0/16` | no | no |
| static route in `tgw-rt` | | `10.39.1.0/24` | `10.39.2.0/24` |
| its subnets' route to the other side | main table: `10.39.1.0/24`, `10.39.2.0/24` to `tgw` | `vpc-x-routable`: `10.32.0.0/16` to `tgw` | `vpc-y-routable`: the same |

When you attach a VPC, AWS asks for "one subnet from each Availability Zone", and those subnets "serve as the entry and exit points" for the transit gateway's traffic. Using the routable subnet puts the transit gateway's own interface in the routable range, next to the NAT gateway, and traffic arriving from the transit gateway follows that subnet's route table (here `vpc-x-routable`).

In the lab, `rx`'s attachment port uses the attachment subnet's table too.

```show
title: tgw-rt, built without 10.0.0.0/16
text: Step through the transit gateway route table as Task 2 builds it, and the request's way to vpc-prod.
simplifies: vpc-y is left out of the picture (its static route is added the same way); one TCP SYN is followed, and the security group is shown only where it drops the packet.
stage:
  nodes:
    vmx: {at: [40, 160], kind: host, label: "10.0.1.10"}
    rx: {at: [260, 160], kind: router, label: "VPC router vpc-x"}
    natx: {at: [260, 40], kind: gateway, label: "10.39.1.10"}
    hub: {at: [500, 160], kind: router, label: "transit gateway"}
    vrouter: {at: [720, 160], kind: router, label: "VPC router vpc-prod"}
    web1: {at: [930, 160], kind: host, label: "10.32.0.10"}
  links: [vmx-rx, rx-natx, {rx-hub: vpc-x att.}, {hub-vrouter: prod att.}, vrouter-web1]
tables:
  "hub: tgw-rt":
    columns: [destination, attachment, type]
    rows: []
simulate:
  - caption: "All three attachments are associated with tgw-rt: what arrives from any of them is looked up there. The table is still empty."
  - caption: "vpc-prod propagates: its range 10.32.0.0/16 appears, pointing at its attachment."
    tables: {"hub: tgw-rt": {set: [["10.32.0.0/16", "vpc-prod", "propagated"]]}}
  - caption: "vpc-x and vpc-y don't propagate. Their routable ranges go in as static routes instead; 10.0.0.0/16 never appears."
    tables: {"hub: tgw-rt": {set: [["10.39.1.0/24", "vpc-x", "static"], ["10.39.2.0/24", "vpc-y", "static"]]}}
  - caption: "Now the translated packet gets through: vpc-x-routable sends 10.32.0.0/16 to the transit gateway, and tgw-rt sends it on to vpc-prod."
    send:
      - {path: [vmx, rx, natx], label: "10.0.1.10 > 10.32.0.10", color: "#1c7ed6"}
      - {path: [natx, rx, hub, vrouter], label: "10.39.1.10 > 10.32.0.10", color: "#2b8a3e", at: 1.2}
  - caption: "vrouter would deliver it to web1, but web1's security group allows HTTP only from 10.32.0.0/16, and the source is 10.39.1.10: dropped. Part 3 opens it."
    send: [{from: vrouter, to: web1, label: "10.39.1.10 > 10.32.0.10", color: "#2b8a3e", drop: "security group"}]
```

**Predict.** Suppose you had let all three attachments propagate into `tgw-rt`. What would AWS put in the table for `10.0.0.0/16`, and what would become of the connections in this lab?

**Task 2.** On `ctl`, write `/root/cloud/transit.tf` with the transit gateway, `tgw-rt`, the three attachments and associations, `vpc-prod`'s propagation, the two static routes, and the subnet routes on both sides, and apply it.

```bash on:ctl
cat > /root/cloud/transit.tf <<'TF'
resource "aws_ec2_transit_gateway" "tgw" {
  default_route_table_association = "disable"
  default_route_table_propagation = "disable"
  tags                            = { Name = "tgw" }
  timeouts {
    create = "3m"
    delete = "3m"
  }
}

resource "aws_ec2_transit_gateway_route_table" "main" {
  transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  tags               = { Name = "tgw-rt" }
}

# vpc-prod attaches in its two private subnets (one per zone); vpc-x and vpc-y in their routable subnets
locals {
  tgw_attach = {
    prod = { name = "vpc-prod", vpc = aws_vpc.prod.id, subnets = [for s in aws_subnet.private : s.id] }
    x    = { name = "vpc-x", vpc = aws_vpc.legacy["x"].id, subnets = [aws_subnet.routable["x"].id] }
    y    = { name = "vpc-y", vpc = aws_vpc.legacy["y"].id, subnets = [aws_subnet.routable["y"].id] }
  }
}

resource "aws_ec2_transit_gateway_vpc_attachment" "vpc" {
  for_each           = local.tgw_attach
  transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  vpc_id             = each.value.vpc
  subnet_ids         = each.value.subnets
  tags               = { Name = each.value.name }
}

resource "aws_ec2_transit_gateway_route_table_association" "vpc" {
  for_each                       = local.tgw_attach
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.vpc[each.key].id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.main.id
}

# only vpc-prod's range is learned; the two 10.0.0.0/16 VPCs never propagate
resource "aws_ec2_transit_gateway_route_table_propagation" "prod" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.vpc["prod"].id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.main.id
}

resource "aws_ec2_transit_gateway_route" "routable" {
  for_each                       = local.routable
  destination_cidr_block         = each.value
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.vpc[each.key].id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.main.id
}

# the routable subnet (the NAT gateway's, and the attachment's): vpc-prod through the transit gateway
resource "aws_route_table" "legacy_routable" {
  for_each = local.routable
  vpc_id   = aws_vpc.legacy[each.key].id
  tags     = { Name = "${local.legacy[each.key]}-routable" }
}

resource "aws_route" "routable_to_prod" {
  for_each               = local.routable
  route_table_id         = aws_route_table.legacy_routable[each.key].id
  destination_cidr_block = aws_vpc.prod.cidr_block
  transit_gateway_id     = aws_ec2_transit_gateway.tgw.id
  depends_on             = [aws_ec2_transit_gateway_vpc_attachment.vpc]
}

resource "aws_route_table_association" "legacy_routable" {
  for_each       = local.routable
  subnet_id      = aws_subnet.routable[each.key].id
  route_table_id = aws_route_table.legacy_routable[each.key].id
}

# vpc-prod's way back: each routable range through the transit gateway, in each zone's private route table
resource "aws_route" "prod_to_routable" {
  for_each = {
    for p in setproduct(keys(local.routable), keys(aws_route_table.private)) : "${p[0]}-${p[1]}" => p
  }
  route_table_id         = aws_route_table.private[each.value[1]].id
  destination_cidr_block = local.routable[each.value[0]]
  transit_gateway_id     = aws_ec2_transit_gateway.tgw.id
  depends_on             = [aws_ec2_transit_gateway_vpc_attachment.vpc]
}
TF
cd /root/cloud && tofu apply -auto-approve -input=false -no-color
```

<details class="deeper"><summary>Going deeper: one route per range and per zone</summary>

`prod_to_routable` needs a route for each routable range in each of `vpc-prod`'s private route tables, `rt-private-a` and `rt-private-b` from `cloud-design-zones-availability-zones`: `setproduct(keys(local.routable), keys(aws_route_table.private))` lists every pair (`["x", "a"]`, `["x", "b"]`, `["y", "a"]`, `["y", "b"]`), the `for` expression keys each pair by its two names (`x-a` …), and `each.value[0]` and `each.value[1]` pick the range and the table.

</details>

Look at the transit gateway in the API, then at what `hub` built from it:

```bash on:ctl
cloud-show tgw
cloud-show routes
```

```bash on:hub
ip route show vrf tgw-rt
```

```text
tgw-attach-2b2ba7fec09f40dd4 vpc vpc-prod: associated with tgw-rtb-0f71487e172bde9d0, tgw-rt; propagates to tgw-rtb-0f71487e172bde9d0, tgw-rt
tgw-attach-364d660f71b92960c vpc vpc-x: associated with tgw-rtb-0f71487e172bde9d0, tgw-rt; propagates to tgw-rtb-0f71487e172bde9d0
tgw-attach-06ff2623b727ee216 vpc vpc-y: associated with tgw-rtb-0f71487e172bde9d0, tgw-rt; propagates to tgw-rtb-0f71487e172bde9d0
tgw-rtb-0f71487e172bde9d0: no static routes
tgw-rt: 10.39.2.0/24 static -> tgw-attach-06ff2623b727ee216 (vpc-y)
tgw-rt: 10.39.1.0/24 static -> tgw-attach-364d660f71b92960c (vpc-x)
10.32.0.0/16 via 10.255.1.0 dev eth1 onlink 
10.39.1.0/24 via 10.255.2.0 dev eth2 onlink 
10.39.2.0/24 via 10.255.3.0 dev eth3 onlink 
10.255.1.0/31 dev eth1 proto kernel scope link src 10.255.1.1 
10.255.2.0/31 dev eth2 proto kernel scope link src 10.255.2.1 
10.255.3.0/31 dev eth3 proto kernel scope link src 10.255.3.1 
```

`vmx`'s request now reaches `vpc-prod`, and stops there. On `vrouter`, the security group's drop counter for `web1` goes up each time `vmx` tries:

```bash on:vrouter
nft list table inet vpc | grep "web1: no security group rule allows it inbound"
```

### What happened

`cloud-show tgw` also lists `tgw-rtb-…`, the default route table that the lab's API (moto) creates and fills although the code turned it off (on AWS, "each attachment can be associated with one route table"). `hub` builds only `tgw-rt`.

`tgw-rt` holds three routes and none of them is `10.0.0.0/16`: the transit gateway can send to `vpc-x` and `vpc-y` only at addresses that are theirs alone. The links `10.255.x.x` are the lab's attachment links, with no counterpart in a real cloud.

Each direction used a different table in `vpc-x`: `vmx`'s packets the app subnet's, the NAT gateway's packets and the transit gateway's the routable subnet's.

The packet now dies at `vrouter`, one hop before `web1`: the network path works, the security group doesn't know the new source yet.

The Predict: with propagation on, `vpc-x` and `vpc-y` both offer `10.0.0.0/16`. AWS documents what happens: the routes of the VPC attached later "aren't propagated", so the table keeps one `10.0.0.0/16`, to whichever shop was attached first, and the other shop can't be reached at that range at all.

The first shop's routable range would also arrive propagated, next to its static route, and the static route has the higher priority. The NAT path would still work, because no packet is ever sent to `10.0.0.0/16`; but `tgw-rt` would hold a route that sends anything for `10.0.1.10` to one shop.

The lab's model differs in one detail: cloudsync keeps one route for the range too, but the one it reads last, not the first attached.

```quiz
question: "In AWS's design, which subnet's route table does traffic arriving from the transit gateway in vpc-x follow?"
choices:
  - text: "The route table of the attachment's subnet, vpc-x-routable"
    correct: true
    why: "The attachment subnets are the transit gateway's entry and exit points in the VPC, so their route table decides; here its local routes deliver 10.39.1.10 to the NAT gateway."
  - text: "Always the VPC's main route table"
    why: "Only if the attachment subnet has no explicit association; vpc-x-routable has one."
  - text: "The transit gateway route table tgw-rt"
    why: "tgw-rt decides inside the transit gateway. Once the packet is in the VPC, the VPC's own route tables decide."
```

## Part 3 — Let the translated addresses in, and see who arrives

**Why.** A security group judges packets by what they carry, and after the NAT gateway they carry its address. `web` allows HTTP from `10.32.0.0/16` only, so the order services are refused until the group knows the routable ranges.

**How.** One more `aws_security_group_rule` on `web`: TCP port 80 from `10.39.1.0/24` and `10.39.2.0/24`, taken from the plan's outputs again. A separate rule, not a change to the existing ones, so `vpc-prod`'s own access stays as it is. Nothing else changes.

```show
title: Two order services, one address, two clients
text: Step through vmx and vmy each fetching web1's page after Task 3.
simplifies: The SYN, the page and the reply are drawn as one request and one reply per VM; the TCP handshake and the zone hosts are left out.
stage:
  nodes:
    vmx: {at: [40, 60], kind: host, label: "vmx 10.0.1.10"}
    rx: {at: [230, 110], kind: router, label: "rx"}
    natx: {at: [400, 20], kind: gateway, label: "natx 10.39.1.10"}
    vmy: {at: [40, 300], kind: host, label: "vmy 10.0.1.10"}
    ry: {at: [230, 250], kind: router, label: "ry"}
    naty: {at: [400, 340], kind: gateway, label: "naty 10.39.2.10"}
    hub: {at: [520, 180], kind: router, label: "transit gateway"}
    vrouter: {at: [730, 180], kind: router, label: "vrouter"}
    web1: {at: [930, 180], kind: host, label: "web1 10.32.0.10"}
  links: [vmx-rx, rx-natx, rx-hub, vmy-ry, ry-naty, ry-hub, hub-vrouter, vrouter-web1]
tables:
  "web1: connections to port 80":
    columns: [client web1 sees, really]
    rows: []
simulate:
  - caption: "vmx's request leaves natx from 10.39.1.10. web's new rule allows 10.39.1.0/24, and web1 answers."
    send:
      - {path: [vmx, rx, natx], label: "GET from 10.0.1.10", color: "#1c7ed6"}
      - {path: [natx, rx, hub, vrouter, web1], label: "GET from 10.39.1.10", color: "#2b8a3e", at: 1.2}
    tables: {"web1: connections to port 80": {set: [["10.39.1.10", "vmx"]]}}
  - caption: "At the same moment vmy, with the very same address, sends its request. It leaves naty from 10.39.2.10, a different client to web1."
    send:
      - {path: [vmy, ry, naty], label: "GET from 10.0.1.10", color: "#1c7ed6"}
      - {path: [naty, ry, hub, vrouter, web1], label: "GET from 10.39.2.10", color: "#e8590c", at: 1.2}
    tables: {"web1: connections to port 80": {set: [["10.39.2.10", "vmy"]]}}
  - caption: "Each reply goes to a routable address: vpc-prod's table and tgw-rt's static routes send it to the right shop, and each NAT gateway turns the destination back into 10.0.1.10."
    send:
      - {path: [web1, vrouter, hub, rx, natx], label: "to 10.39.1.10", color: "#2b8a3e"}
      - {path: [web1, vrouter, hub, ry, naty], label: "to 10.39.2.10", color: "#e8590c"}
  - caption: "natx and naty hand the replies back to their own VM, 10.0.1.10 in each VPC. Neither 10.0.0.0/16 ever left its VPC."
    send:
      - {path: [natx, rx, vmx], label: "to 10.0.1.10", color: "#1c7ed6"}
      - {path: [naty, ry, vmy], label: "to 10.0.1.10", color: "#1c7ed6"}
```

```show
title: natx's routable side, live
text: Real packets on natx's port in vpc-x's routable subnet while you run the test vmx fetches web1's page every second for 30 seconds. Each SYN arrives from vmx as 10.0.1.10 and leaves again from 10.39.1.10.
live: {link: "natx:eth1", filter: tcp port 80}
```

**Predict.** Once both fetches work, which source addresses will `web1` log? And could `web1` open a connection to `vmx` the same way?

**Task 3.** On `ctl`, add the rule in a file of its own, `/root/cloud/overlap-web.tf`, and apply it.

```bash on:ctl
cat > /root/cloud/overlap-web.tf <<'TF'
# vmx and vmy arrive from their NAT gateways' addresses, in the routable ranges: allow HTTP from those ranges only
resource "aws_security_group_rule" "web_from_routable" {
  security_group_id = aws_security_group.web.id
  type              = "ingress"
  protocol          = "tcp"
  from_port         = 80
  to_port           = 80
  cidr_blocks       = values(local.routable)
}
TF
cd /root/cloud && tofu apply -auto-approve -input=false -no-color
```

In **Tests**, start **Who opens connections to web1**, then **vmx fetches web1's page every second for 30 seconds** and **vmy fetches web1's page every second for 30 seconds** together. When they are done, look at each NAT gateway's connection table (**natx's translations** in Tests, or by hand on `naty`):

```bash on:naty
conntrack -L -p tcp --dport 80 2>/dev/null | tail -n 6
```

`vmx`'s fetches, then the SYNs `web1` saw (from **Who opens connections to web1**):

```text
03:09:13 hello from web1
03:09:14 hello from web1
...
03:09:13.503872 IP 10.39.1.10.37608 > 10.32.0.10.80: Flags [S], seq 2522914337, win 64240, options [mss 1460,sackOK,TS val 432286553 ecr 0,nop,wscale 7], length 0
03:09:40.316868 IP 10.39.2.10.36032 > 10.32.0.10.80: Flags [S], seq 1241608431, win 64240, options [mss 1460,sackOK,TS val 1814167861 ecr 0,nop,wscale 7], length 0
...
```

On `natx` (**natx's translations**):

```text
tcp      6 8 TIME_WAIT src=10.0.1.10 dst=10.32.0.10 sport=37608 dport=80 src=10.32.0.10 dst=10.39.1.10 sport=80 dport=37608 [ASSURED] mark=0 use=1
...
```

On `naty`:

```text
tcp      6 6 TIME_WAIT src=10.0.1.10 dst=10.32.0.10 sport=36032 dport=80 src=10.32.0.10 dst=10.39.2.10 sport=80 dport=36032 [ASSURED] mark=0 use=1
...
```

(trimmed: one fetch, one SYN and one translation per shop; the load balancer's health checks from `10.32.240.10` left out of the capture)

### What happened

Both shops reach `web1`, and `web1` sees two different clients, `10.39.1.10` and `10.39.2.10`, never `10.0.1.10`: that address never left either VPC.

The conntrack line on each NAT gateway is the translation written down: the original direction from `10.0.1.10`, the reply direction to the gateway's own address, and the NAT gateway matches each reply against it to restore the destination.

The Predict's second half: no. `web1` could send to `10.39.1.10`, and the transit gateway would deliver it, but there is no translation on `natx` for a connection nobody inside `vpc-x` started, so nothing reaches `vmx`; AWS states it as a rule, connections "must always be initiated from within the VPC containing the NAT gateway".

That is why AWS's example puts a load balancer in VPC B's routable subnet: something with a routable address of its own has to accept the connection on the instances' behalf.

```quiz
question: "web1's logs show 10.39.1.10 for every request from vpc-x. What does that tell you about the client?"
choices:
  - text: "Only that it came through natx from vpc-x; which VM sent it, the NAT gateway's connection table knows, not web1"
    correct: true
    why: "Every VM behind natx shares 10.39.1.10. web1 sees the NAT gateway, and tells connections apart only by their source port."
  - text: "That it came from vmx"
    why: "Today vmx is the only VM in vpc-x, but anything that vpc-x-app's route table sends to natx arrives as 10.39.1.10 too."
  - text: "Nothing: the address is random"
    why: "It is the NAT gateway's own address in its subnet, and it stays the same for as long as the NAT gateway exists."
```

```quiz
question: "Could web's rule allow 10.0.1.10/32 instead of the routable ranges?"
choices:
  - text: "It would match nothing useful: no packet from vmx or vmy reaches vpc-prod with that source"
    correct: true
    why: "The NAT gateways rewrite the source before the packet leaves the shops' VPCs; and a rule for 10.0.1.10 couldn't tell the two shops apart anyway."
  - text: "Yes, security groups see the original source"
    why: "A security group sees the packet as it arrives, after the NAT gateway."
  - text: "Yes, but only for vmx"
    why: "No packet with source 10.0.1.10 ever arrives at vrouter."
```

## The real cloud against what we built

| | AWS | Azure | Google Cloud | This lab |
|---|---|---|---|---|
| two networks with the same range, joined directly | not routed: a transit gateway doesn't route between VPCs with identical ranges | virtual networks you peer "must have nonoverlapping IP address spaces" | peered networks can't have overlapping subnet ranges | `tgw-rt` never holds `10.0.0.0/16` |
| private-to-private translation for that | private NAT gateway in a routable subnet, plus a transit gateway with static routes | Azure NAT Gateway is for outbound connectivity to the Internet, with public addresses; Azure Virtual Private Network (VPN) Gateway NAT rules handle overlap with on-premises networks over IPsec site-to-site connections only, not VNet-to-VNet | Private NAT: Inter-VPC NAT between VPC networks on a Network Connectivity Center hub, and Hybrid NAT to on-premises or other clouds | `natx`, `naty`: Linux `masquerade` on a node in the routable subnet |
| where the translated address comes from | the NAT gateway's subnet | (VPN Gateway: the rule's External Mapping range) | a subnet of purpose `PRIVATE_NAT` | the lab's map: `.10` of the routable subnet |
| who can start a connection | only the VPC with the NAT gateway | static VPN NAT rules both ways; dynamic ones only from the Internal Mapping side | source NAT on egress, destination NAT only for established response packets | the VM's side only |
| what the destination may be | a routable address; to reach a service in another overlapping VPC, AWS's example adds a load balancer there | | "a non-overlapping … subnetwork in a connected network" | `web1`, in a VPC that overlaps nothing |
| translation in the transit hub itself | 1:1 NAT on transit gateway attachments (see Further consideration) | | | not modeled |

## Summary

- Two networks with the same range can't be routed to each other by address: a route table can send one destination prefix to
  only one of them. A transit gateway doesn't route between VPCs with identical ranges.
- The way around it is a second, routable range per VPC. The original range stays local, and everything outside talks only to
  routable addresses.
- A private NAT gateway in a subnet of the routable range rewrites each packet's source, so what leaves the VPC has a unique
  address. Connections must start behind it.
- You turned propagation off for the two overlapping VPCs and gave the transit gateway static routes for their routable
  ranges, so the shared range never reached its route table.
- Each hop looks the packet up in its own route table: the app subnet's points at the NAT gateway, and the NAT gateway's
  subnet's points at the transit gateway.
- You let the translated addresses in with a security group rule, and saw the web server log one address per shop, never the
  VMs' own.
- Translation joins the networks without changing the VMs, but it hides which VM sent a request. Renumbering is still the
  permanent fix.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Non-routable range | a VPC range that may overlap others, so nothing outside the VPC ever learns it | Concepts for this lab |
| Routable range | a VPC range that nothing else uses, which the rest of the network talks to | Concepts for this lab |
| Secondary range | an IPv4 range associated with a VPC after its first one, local to the VPC like the first | Concepts for this lab |
| Private NAT gateway | a NAT gateway for other VPCs or on-premises networks, with an address from its own subnet | Concepts for this lab |
| Propagation | an attachment installing its VPC's ranges in a transit gateway route table | Concepts for this lab |
| Static route | a route you enter yourself; it has priority over a propagated one for the same destination | Concepts for this lab |
| Attachment subnet | the subnet where a transit gateway's traffic enters and leaves a VPC | Part 2 |
| Connection table | the NAT gateway's record of each translation, used to restore a reply's destination | Part 3 |

## Verify

```console
labctl check cloud-design-zones-overlapping-ranges
```

## Security lens

- **The NAT gateway is a one-way door, and that is a feature.** Nothing in `vpc-prod`, or anywhere the transit gateway reaches, can open a connection to `vmx` or `vmy`: a private NAT gateway accepts only replies to connections started behind it. A shop that must also serve requests needs something deliberate in its routable range (AWS's example uses a load balancer), and that is the only thing you expose.
- **Allow the routable ranges, as narrowly as you can.** The rule in Task 3 allows two `/24`s on port 80 only, not `10.0.0.0/16`, which would admit whichever network next appears with that range. If nothing but the NAT gateway will ever live in a routable subnet, its single address is narrower still.
- **Attribution moves to the NAT gateway.** `web1`'s logs show one address per shop. To trace a request to a VM you need the NAT gateway's connection records and timestamps; plan where those come from before an incident, not during one.
- **Keep the overlapping range out of the hub.** Leaving propagation off for `vpc-x` and `vpc-y` is not just tidiness: one `10.0.0.0/16` route in `tgw-rt` sends traffic meant for one company's VMs to the other's.

## Further consideration

1. AWS now offers 1:1 NAT on transit gateway attachments: for a VPC attachment, when a rule's `MatchSourceCidr` exactly equals one of the VPC's ranges, the transit gateway "replaces the propagated route for that CIDR with a route to the rule's `NatCidr`", and AWS's own example maps two `10.0.0.0/16` VPCs to `10.11.0.0/16` and `10.12.0.0/16` ([*Routing behavior for 1:1 NAT in AWS Transit Gateway*](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-nat-routing.html)). What would this lab need instead of `natx`, `naty` and the routable subnets, and what would `web1` see as the client then?
2. Both shops now sit in one transit gateway route table, so `vmx` could open connections to anything in `10.39.2.0/24`. How would you use two route tables, one for `vpc-prod` and one for the shops, so the shops reach `vpc-prod` and never each other?
3. `vpc-x`'s only attachment subnet is in `us-east-1a`. AWS says resources in Availability Zones with no attachment "cannot reach the transit gateway". What else would `vpc-x` need before it put VMs in a second zone, and would one private NAT gateway still be enough?
4. Next year Halden wants `vmx` to receive orders from the catalog, not only call it. Compare a load balancer in `vpc-x-routable` (AWS's example) with renumbering `vpc-x` into the address plan: what does each cost, and which one ends the overlap?

## Reference

- [AWS, *NAT gateway use cases*](https://docs.aws.amazon.com/vpc/latest/userguide/nat-gateway-scenarios.html), "Access your network using allow-listed IP addresses" and "Enable communication between overlapping networks": routable and non-routable ranges, a routable subnet with a private NAT gateway, propagation disabled, attachments in the routable range, static transit gateway routes, the route tables, the Application Load Balancer in VPC B (Concepts, Parts 1–3)
- [AWS, *NAT gateways*](https://docs.aws.amazon.com/vpc/latest/userguide/vpc-nat-gateway.html): public and private connectivity types, no Elastic IP address on a private NAT gateway, the internet gateway drops its traffic, connections initiated only from the VPC, traffic from the NAT gateway's private address (Concepts, Part 3, comparison)
- [AWS, *NAT gateway basics*](https://docs.aws.amazon.com/vpc/latest/userguide/nat-gateway-basics.html): up to 55,000 simultaneous connections per destination per IPv4 address and up to 8 IPv4 addresses per NAT gateway (Concepts)
- [AWS, *NAT gateway use cases*](https://docs.aws.amazon.com/vpc/latest/userguide/nat-gateway-scenarios.html): enabling communication between overlapping networks with separate route tables (Concepts, Part 3)
- [AWS, *Amazon VPC attachments in AWS Transit Gateway*](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-vpc-attachments.html): one subnet per Availability Zone as entry and exit points, attachment subnet route tables, no routing between VPCs with identical CIDRs and no propagation for the later one (Concepts, Part 2, Further consideration)
- [AWS, *How AWS Transit Gateway works*](https://docs.aws.amazon.com/vpc/latest/tgw/how-transit-gateways-work.html): a VPC attachment propagates the VPC's CIDR blocks; a static route has the higher priority over a propagated one; each attachment can be associated with one route table (Concepts, Part 2)
- [AWS, *Routing behavior for 1:1 NAT in AWS Transit Gateway*](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-nat-routing.html): NAT rules on attachments, system routes, the two-VPC example (comparison, Further consideration)
- [Microsoft Learn, *What is Azure NAT Gateway?*](https://learn.microsoft.com/en-us/azure/nat-gateway/nat-overview): outbound connectivity to the Internet with public IP addresses, no unsolicited inbound connections (comparison)
- [Microsoft Learn, *About NAT on VPN Gateway*](https://learn.microsoft.com/en-us/azure/vpn-gateway/nat-overview): overlapping address spaces with on-premises networks, static and dynamic rules, External Mappings, IPsec cross-premises connections only (comparison)
- [Microsoft Learn, *Create, change, or delete a virtual network peering*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-network-manage-peering): peered virtual networks must have nonoverlapping address spaces (comparison)
- [Google Cloud, *Private NAT*](https://docs.cloud.google.com/nat/docs/private-nat): Inter-VPC NAT and Hybrid NAT, the `PRIVATE_NAT` subnet, destinations in non-overlapping subnets, source NAT on egress and destination NAT for responses (comparison)
- [Google Cloud, *VPC Network Peering*](https://docs.cloud.google.com/vpc/docs/vpc-peering): no overlapping subnet ranges between peered networks (comparison)
- [RFC 1918, *Address Allocation for Private Internets*](https://www.rfc-editor.org/rfc/rfc1918.html), §4, February 1996: merging companies and renumbering (Introduction)
- [RFC 1631, *The IP Network Address Translator (NAT)*](https://www.rfc-editor.org/rfc/rfc1631.html), §1, K. Egevang and P. Francis, May 1994: why NAT was proposed, its advantage and its cost (Introduction)
- RFC 3022, [*Traditional IP Network Address Translator (Traditional NAT)*](https://www.rfc-editor.org/rfc/rfc3022.html), P. Srisuresh, K. Egevang, January 2001: NAPT, sessions outbound from the private network (Introduction, Concepts)
- [AWS What's New, *Amazon Virtual Private Cloud (VPC) now allows customers to expand their existing VPCs*](https://aws.amazon.com/about-aws/whats-new/2017/08/amazon-virtual-private-cloud-vpc-now-allows-customers-to-expand-their-existing-vpcs/), August 29, 2017: secondary ranges (Concepts)
- [AWS What's New, *AWS Removes NAT Gateway's Dependence on Internet Gateway for Private Communications*](https://aws.amazon.com/about-aws/whats-new/2021/06/aws-removes-nat-gateways-dependence-on-internet-gateway-for-private-communications/), June 10, 2021: private NAT gateways (Concepts)
