# IPv6 next to IPv4: dual-stack subnets and an egress-only internet gateway

## Introduction

**Where the module stands.** `cloud-design-primer` told this module's story: one Virtual Private Cloud (VPC)
grows into many, on an address plan that can't be redone. `address-plan` and `availability-zones` built
`vpc-prod` over two zones on that plan, in Internet Protocol version 4 (IPv4) only.

**What it is.** A dual-stack network runs IPv4 and Internet Protocol version 6 (IPv6) side by side: every subnet keeps its IPv4 range and gets
an IPv6 one too, with routes and filter rules of its own. The problem it brings in a cloud is that the IPv6
addresses a VPC takes from Amazon's pool are public, so a private subnet can no longer lean on private addresses; routes and
filters alone decide who can reach a server. The Concepts below show how.

**Where it came from.** S. Deering of Xerox and R. Hinden of Ipsilon Networks published the first IPv6 specification, Request for Comments (RFC) 1883, in December 1995 as the successor to IPv4. The first change it lists is the address, from 32 to 128 bits, for many more nodes and more levels of hierarchy ([RFC 1883 §1](https://www.rfc-editor.org/rfc/rfc1883.html#section-1)).

**IPv6 in a VPC.** VPCs got IPv6 on December 1, 2016, first in the US East (Ohio) Region, and Amazon Web Services (AWS) chose dual stack so that instances stay compatible with both versions ([Barr, 2016](https://aws.amazon.com/blogs/aws/new-ipv6-support-for-ec2-instances-in-virtual-private-clouds/)). The egress-only internet gateway arrived in the same December 2016 release.

**Where this lab fits.** This is the third lab of the `zones` series, after `availability-zones`, whose solution
it starts from. It adds IPv6 to `vpc-prod`, an egress-only internet gateway for the private subnets and a network
access control list (ACL) on their edge. `overlapping-ranges` comes next.

## Scenario

Halden Outfitters' web servers have to fetch product feeds from suppliers, and two of those suppliers now publish their feeds over IPv6 only.

`vpc-prod`, Halden's AWS VPC, speaks only IPv4 so far: its web servers sit in private subnets whose only way out is the IPv4 Internet, through their zone's Network Address Translation (NAT) gateway, and the load balancer from `cloud-design-zones-availability-zones` is the only thing the Internet can reach.

Your job: make `vpc-prod` dual stack, IPv4 and IPv6 side by side, so `web1` and `web2` can reach IPv6 servers on the Internet, while nobody on the Internet can open a connection to them, even though every IPv6 address in the VPC is a public one.

Then narrow what the private subnets may send out at all.

| Node | Role | Addresses |
|---|---|---|
| `ctl` | you: OpenTofu in `/root/cloud`, `cloud-show`, which prints what the cloud holds | `10.250.0.10` on the provider's control network |
| `web1`, `web2` | web servers in `a-private` (`us-east-1a`) and `b-private` (`us-east-1b`), behind zone hosts `za` and `zb` | `10.32.0.10`, `10.32.16.10`; IPv6 from your code in Task 1 |
| `vrouter` | `vpc-prod`'s VPC router, run by the cloud | `eth1`, `eth2` toward the web servers, `eth5` the internet gateway, `eth8` the egress-only internet gateway |
| `igw` | the internet gateway `igw-prod` from the last step | `eth1` toward `vrouter`, `eth2` `2001:db8:ff00::1` toward the Internet |
| `eigw` | the egress-only internet gateway `eigw-prod` you create in Task 2 | `eth1` toward `vrouter`, `eth2` `2001:db8:ff01::1` toward the Internet |
| `inet` | the Internet | `2001:db8:ff00::2` (`igw`), `2001:db8:ff01::2` (`eigw`), `2001:db8:ffff::1` (`user`'s network) |
| `user` | someone on the Internet, serves `hello from user` on port 80 | `203.0.113.10`, `2001:db8:ffff::10` |

## Before you start

- `cloud-design-zones-availability-zones`: the series' earlier steps; this lab starts with their solutions applied: `vpc-prod` with two private and two public subnets, the internet gateway, `rt-public` and the load balancer.
- `cloud-design-primer`: subnets, route tables, gateways and the address plan, if they are new to you.
- `cloud-foundations`, its security group lab: stateful filtering on a network interface.
- The basics of IPv6: how an address and a prefix are written, the default route, and link-local addresses, which are used on one link only.

## Concepts for this lab

**IPv6 in a VPC is an extra range, not a new network.** A VPC "must have an associated IPv4 CIDR block" (Classless Inter-Domain Routing range), and you can "optionally associate" one or more IPv6 blocks as well.

You can ask for an IPv6 block "from Amazon's pool of IPv6 addresses", and then "you cannot choose the range of IP addresses yourself". In AWS's own example the VPC gets a `/56` and a subnet takes a `/64` from it; AWS allows subnet sizes "between /44 and /64 in increments of /4".

Nothing about IPv4 changes: the subnets and virtual machines (VMs) keep their IPv4 ranges and addresses, and IPv6 runs next to it with its own routes and filter rules. That is dual stack.

IPv6 itself is the successor to IPv4, with addresses of 128 bits instead of 32 ([RFC 1883 §1](https://www.rfc-editor.org/rfc/rfc1883.html#section-1)).

**Reserved addresses, as in IPv4.** In every IPv6 subnet "the first four IPv6 addresses and the last IPv6 address" are reserved, and the first one after the network address, `::1`, is "reserved by AWS for the VPC router". The router also has link-local addresses, among them `fe80:ec2::1`.

**Amazon-provided IPv6 addresses are public.** Unlike `10.32.0.0/16`, an IPv6 block you take from Amazon's pool is never private: such addresses "are globally unique, and therefore public by default" ([AWS, *Enable internet access for a VPC using an internet gateway*](https://docs.aws.amazon.com/vpc/latest/userguide/VPC_Internet_Gateway.html)).

AWS does also offer *private* IPv6 addresses, meaning ones that "are not advertised and cannot be advertised on the Internet from AWS": Unique Local Address (ULA) ranges starting with fc or fd, or global unicast ranges you own and use privately, both only through Amazon VPC IP Address Manager (IPAM) ([AWS, *IP addressing for your VPCs and subnets*](https://docs.aws.amazon.com/vpc/latest/userguide/vpc-ip-addressing.html)). This lab uses the Amazon-provided kind.

RFC 4291 §2.5.4 gives global unicast addresses (other than those starting with 000) a 64-bit interface ID, so a subnet prefix is normally 64 bits long.

Because the address is public, the question "can the Internet reach this VM?" is answered by routes and filters alone, not by the address. Give a subnet a route `::/0` to the internet gateway and its VMs can be reached from anywhere their security group allows; that is what a public subnet is, in IPv6 too.

**The egress-only internet gateway.** For a subnet that should reach out but never be reached, AWS has a gateway made for IPv6: it "allows outbound communication over IPv6 from instances in your VPC to the internet, and prevents the internet from initiating an IPv6 connection with your instances". It is "stateful": it forwards what the instances send "and then sends the response back". It is "for use with IPv6 traffic only"; for IPv4, the same job is a NAT gateway's.

You use it with a route: "a route to your route table that points all IPv6 traffic (`::/0`) ... to the egress-only internet gateway". There is no address translation: the VM's own address goes out, and the reply comes back to it. AWS charges nothing for an egress-only internet gateway, but Amazon Elastic Compute Cloud (EC2) data transfer charges still apply ([AWS, *Enable outbound IPv6 traffic using an egress-only internet gateway*](https://docs.aws.amazon.com/vpc/latest/userguide/egress-only-internet-gateway.html)).

**Why AWS added it.** In IPv4, a public address is translated one to one to the instance's private address. With IPv6 the instance's own address is public, which, as Jeff Barr wrote, "means that you need another mechanism to create private subnets". He described the new gateway as an internet gateway "mated to a Security Group" ([Barr, 2016](https://aws.amazon.com/blogs/aws/new-ipv6-support-for-ec2-instances-in-virtual-private-clouds/)).

**Why it needs a network ACL, not a security group.** A security group belongs to a network interface. The egress-only internet gateway has none of its own, and AWS says so: "You can't associate a security group with an egress-only internet gateway to control the traffic that is allowed to reach or leave the egress-only internet gateway. You can use a network ACL to control the traffic to and from the subnet for which the egress-only internet gateway routes traffic."

The web servers' own security group still filters each server; a network ACL filters the whole subnet's edge, every server in it at once, whatever groups they have. A security group is stateful and applies to each interface; a network ACL is stateless and applies to the whole subnet, so the two filter at different layers.

**A network ACL is stateless:** "information about previously sent or received traffic is not saved"; a security group is stateful. AWS evaluates the rules "when traffic enters and leaves the subnet, not as it is routed within a subnet", "starting with the lowest numbered rule", and the first match decides; what matches no numbered rule meets the `*` rule, which denies it. Two consequences for this lab:

- IPv4 and IPv6 rules are separate: "none of the rules for IPv4 traffic apply to IPv6 traffic."
- A reply needs a rule of its own. A web server fetching a page sends from a high source port and gets the answer back to that port, so the subnet's inbound rules must allow the client's *ephemeral* ports. AWS lists them by system: "Many Linux kernels (including the Amazon Linux kernel) use ports 32768-61000", while Elastic Load Balancing and NAT gateways use 1024-65535, and adds that "in practice", to cover the different clients, "you can open ephemeral ports 1024-65535". This lab does.

**The default ACL and IPv6.** Every subnet without an ACL of its own uses the VPC's default one, which allows everything. AWS adds rule 101, all IPv6 traffic, to it "only if you create the VPC with an associated IPv6 CIDR block or associate an IPv6 CIDR block with the VPC". So until Task 4 the default ACL lets all IPv6 through, and the only thing between the Internet and the web servers is the gateway.

**What the lab simplifies.** Every VPC router and gateway is a lab node that cloudsync programs from what the cloud's Application Programming Interface (API) holds. The lab's API ([moto](https://docs.getmoto.org/en/latest/index.html)) gives the first VPC that asks for an Amazon-provided IPv6 block `2400:6500:1::/56`.

The block is in Amazon's pool, as in real AWS, but the lab is offline, so nothing on the real Internet reaches it. Because the block is known, the lab can name every address in advance; on AWS you learn it after the apply.

The links between `vrouter` and the gateways and VMs use the lab's own link-local next hops, `fe80::1` on the router's side and `fe80::2` on a gateway's.

The Internet is one router, `inet`, with a static route for each of `vpc-prod`'s `/64`s to the gateway that subnet uses. moto doesn't list the default ACL's IPv6 rule 101; cloudsync adds it, as AWS does.

## Part 1 — An IPv6 block for vpc-prod

**Why.** Before anything can travel over IPv6, the VPC needs an IPv6 block, each subnet a part of it, and each web server an address in its subnet. The security group needs IPv6 rules as well: none of its IPv4 rules match an IPv6 packet.

**How.** The series re-applies every earlier step's code, so this task writes `prod.tf` again: the same resources with the same names, IPv6 added.

| What | Attribute | Value in this lab |
|---|---|---|
| `aws_vpc.prod` | `assign_generated_ipv6_cidr_block = true` | `2400:6500:1::/56` |
| `aws_subnet.private["a"]`, `["b"]` | `ipv6_cidr_block = cidrsubnet(<the /56>, 8, 0 or 1)` | `2400:6500:1::/64`, `2400:6500:1:1::/64` |
| `aws_subnet.public["a"]`, `["b"]` | the same with 240 and 241, like their IPv4 `/24`s | `2400:6500:1:f0::/64`, `2400:6500:1:f1::/64` |
| `aws_network_interface.web` | `ipv6_addresses = [cidrhost(<its subnet's /64>, 10)]` | `2400:6500:1::a`, `2400:6500:1:1::a` |
| security group `web` | `web_in6`: ICMPv6 from the VPC's `/56`; `web_out6`: everything to `::/0` | |

`cidrsubnet` with 8 new bits cuts the `/56` into 256 `/64`s (`f0` is 240 in hexadecimal); `cidrhost(..., 10)` is `::a`.

```show
title: One /56, four /64s, two VMs
text: Step through what Task 1 adds to vpc-prod and the first IPv6 ping between the zones.
simplifies: The zone hosts, the load balancer and the IPv4 side are left out; one ping is shown as one request and one reply.
stage:
  nodes:
    web1: {at: [60, 80], kind: host, label: "2400:6500:1::a"}
    web2: {at: [60, 260], kind: host, label: "2400:6500:1:1::a"}
    vrouter: {at: [360, 170], kind: router, label: "VPC router"}
    igw: {at: [640, 80], kind: gateway, label: "igw-prod"}
    eigw: {at: [640, 260], kind: gateway, label: "eigw (not yet)"}
  links: [web1-vrouter, web2-vrouter, vrouter-igw, vrouter-eigw]
tables:
  "vpc-prod: IPv6 ranges":
    columns: [what, range]
    rows: []
simulate:
  - caption: "The VPC asks Amazon's pool for an IPv6 block. This lab's API always hands the first VPC the same one."
    tables: {"vpc-prod: IPv6 ranges": {set: [["vpc-prod", "2400:6500:1::/56"]]}}
  - caption: "Each subnet takes a /64 by number: 0 and 1 for the private subnets, 240 and 241 (f0, f1) for the public ones."
    tables: {"vpc-prod: IPv6 ranges": {set: [["a-private", "2400:6500:1::/64"], ["b-private", "2400:6500:1:1::/64"], ["a-public", "2400:6500:1:f0::/64"], ["b-public", "2400:6500:1:f1::/64"]]}}
  - caption: "Each web server's network interface gets host number 10 of its subnet's /64, and the agent puts it on the VM."
    tables: {"vpc-prod: IPv6 ranges": {set: [["web1", "2400:6500:1::a"], ["web2", "2400:6500:1:1::a"]]}}
  - caption: "web1 pings web2. The VPC's own /56 is local in every route table, so vrouter delivers it; web2's group allows ICMPv6 from the /56."
    send:
      - {path: [web1, vrouter, web2], label: "echo request", color: "#1c7ed6"}
      - {path: [web2, vrouter, web1], label: "echo reply", color: "#2b8a3e", at: 1.2}
  - caption: "Nothing goes beyond the VPC yet: no route table has an IPv6 route to either gateway."
    send: [{from: vrouter, to: eigw, label: "to the Internet", color: "#c92a2a", drop: "no route"}]
```

**Predict.** After Task 1, which IPv6 address does `web1` have, and what is its next hop for everything else? Could `web1` reach `user` at `2001:db8:ffff::10` already?

**Task 1.** On `ctl`, write `/root/cloud/prod.tf` again with IPv6 added, and apply it.

```bash on:ctl
cat > /root/cloud/prod.tf <<'TF'
locals {
  prod  = module.plan.subnets["us-east-1-prod"]
  zones = { a = "us-east-1a", b = "us-east-1b" }
  vms   = { web1 = "a", web2 = "b" }
  # each zone's /64 numbers inside the VPC's /56: private 0 and 1, public 240 and 241
  zone6 = { a = 0, b = 1 }
}

resource "aws_vpc" "prod" {
  cidr_block                       = module.plan.vpcs["us-east-1-prod"]
  assign_generated_ipv6_cidr_block = true
  tags                             = { Name = "vpc-prod" }
}

resource "aws_subnet" "private" {
  for_each          = local.zones
  vpc_id            = aws_vpc.prod.id
  cidr_block        = local.prod[each.key].private
  ipv6_cidr_block   = cidrsubnet(aws_vpc.prod.ipv6_cidr_block, 8, local.zone6[each.key])
  availability_zone = each.value
  tags              = { Name = "${each.key}-private" }
}

resource "aws_subnet" "public" {
  for_each          = local.zones
  vpc_id            = aws_vpc.prod.id
  cidr_block        = local.prod[each.key].public
  ipv6_cidr_block   = cidrsubnet(aws_vpc.prod.ipv6_cidr_block, 8, 240 + local.zone6[each.key])
  availability_zone = each.value
  tags              = { Name = "${each.key}-public" }
}

resource "aws_security_group" "web" {
  name   = "web"
  vpc_id = aws_vpc.prod.id
}

resource "aws_security_group_rule" "web_in" {
  for_each          = { icmp = [-1, -1], tcp = [80, 80] }
  security_group_id = aws_security_group.web.id
  type              = "ingress"
  protocol          = each.key
  from_port         = each.value[0]
  to_port           = each.value[1]
  cidr_blocks       = [aws_vpc.prod.cidr_block]
}

resource "aws_security_group_rule" "web_out" {
  security_group_id = aws_security_group.web.id
  type              = "egress"
  protocol          = "-1"
  from_port         = 0
  to_port           = 0
  cidr_blocks       = ["0.0.0.0/0"]
}

# IPv6 rules are rules of their own: an IPv4 range never matches an IPv6 packet
resource "aws_security_group_rule" "web_in6" {
  security_group_id = aws_security_group.web.id
  type              = "ingress"
  protocol          = "icmpv6"
  from_port         = -1
  to_port           = -1
  ipv6_cidr_blocks  = [aws_vpc.prod.ipv6_cidr_block]
}

resource "aws_security_group_rule" "web_out6" {
  security_group_id = aws_security_group.web.id
  type              = "egress"
  protocol          = "-1"
  from_port         = 0
  to_port           = 0
  ipv6_cidr_blocks  = ["::/0"]
}

# host number 10 of each VM's zone subnet: 10.32.0.10 and 10.32.16.10, 2400:6500:1::a and 2400:6500:1:1::a
resource "aws_network_interface" "web" {
  for_each        = local.vms
  subnet_id       = aws_subnet.private[each.value].id
  private_ips     = [cidrhost(local.prod[each.value].private, 10)]
  ipv6_addresses  = [cidrhost(aws_subnet.private[each.value].ipv6_cidr_block, 10)]
  security_groups = [aws_security_group.web.id]
  tags            = { Name = each.key, "pyite:node" = each.key }
}
TF
cd /root/cloud
tofu apply -auto-approve -input=false -no-color -target=aws_subnet.private -target=aws_subnet.public
tofu apply -auto-approve -input=false -no-color
```

<details class="deeper"><summary>Going deeper: why two applies</summary>

Each interface's IPv6 address comes from its subnet's `/64`, which comes from the VPC's `/56`, which AWS hands out only during the apply. In one apply, `hashicorp/aws` 6.75.0 stops in this lab with "Provider produced inconsistent final plan" for the interfaces. `-target` limits the first apply to the subnets and what they depend on, the VPC; the second one then knows every block.

</details>

The plans update the VPC, subnets and network interfaces in place and destroy nothing, so IPv4 keeps running. Look at the API, then at `web1`:

```bash on:ctl
cloud-show vpcs | sed -n '/^vpc-prod /,/^vpc-x /p'
```

```bash on:web1
ip -br addr show eth1
ip -6 route show
ping -6 -c 2 2400:6500:1:1::a
```

```text
vpc-prod vpc-6c2acb8967c17af6f: 10.32.0.0/16 2400:6500:1::/56
  subnet a-private 10.32.0.0/20 2400:6500:1::/64 in us-east-1a, 4090 addresses free
    interface web1 10.32.0.10 2400:6500:1::a
  subnet b-private 10.32.16.0/20 2400:6500:1:1::/64 in us-east-1b, 4090 addresses free
    interface web2 10.32.16.10 2400:6500:1:1::a
  subnet a-public 10.32.240.0/24 2400:6500:1:f0::/64 in us-east-1a, 250 addresses free
    interface eni-bf51ab142da46f8d8 10.57.11.171
  subnet b-public 10.32.241.0/24 2400:6500:1:f1::/64 in us-east-1b, 250 addresses free
    interface eni-c0793d59b477997a0 10.24.103.229
vpc-x vpc-92a516099acbecb35: 10.0.0.0/16
eth1@if46001     UP             10.32.0.10/20 2400:6500:1::a/64 fe80::a8c1:abff:feb0:8e0d/64 
3fff:172:20:20::/64 dev eth0 proto kernel metric 256 pref medium
fe80::/64 dev eth0 proto kernel metric 256 pref medium
fe80::/64 dev eth9 proto kernel metric 256 pref medium
fe80::/64 dev eth1 proto kernel metric 256 pref medium
default via fe80::1 dev eth1 metric 1024 pref medium
PING 2400:6500:1:1::a (2400:6500:1:1::a) 56 data bytes
64 bytes from 2400:6500:1:1::a: icmp_seq=1 ttl=63 time=1.20 ms
64 bytes from 2400:6500:1:1::a: icmp_seq=2 ttl=63 time=0.492 ms
...
```

### What happened

The VPC has two ranges now, one per family, and each subnet a `/64` next to its IPv4 range. The Predict: `web1` has `2400:6500:1::a/64`, and besides its own links its only IPv6 route is the default one, to `fe80::1`, the VPC router's link-local address on its port. `user` is out of reach: no route table of `vpc-prod` has an IPv6 route to anything outside the VPC yet, so `vrouter` drops the packet.

```quiz
question: "Task 1 left web_in (ICMP from 10.32.0.0/16) as it was. Why does the ping to web2 over IPv6 still need web_in6?"
choices:
  - text: "IPv4 and IPv6 are separate in a security group: a rule with cidr_blocks never matches an IPv6 packet, and ICMPv6 is a protocol of its own"
    correct: true
    why: "The security group gets an IPv6 rule with ipv6_cidr_blocks and protocol icmpv6; without it, web2 drops the echo request."
  - text: "Security groups don't allow ICMP at all"
    why: "web_in allows ICMP; it just matches IPv4 only."
  - text: "Because web2 is in a different availability zone"
    why: "The zones don't matter to a security group; the address family does."
```

## Part 2 — Out through the egress-only internet gateway, never in

**Why.** The web servers need a way to the IPv6 Internet, and their public addresses must not become a way in. The internet gateway would carry both directions: anything sent to `2400:6500:1::a` from anywhere would arrive, stopped only by the security group.

In production, pointing a private subnet's IPv6 default route at the regular internet gateway by mistake would let the Internet reach those addresses wherever a security group or network ACL allows it, because IPv6 addresses in a VPC are public by default. The egress-only internet gateway carries only what the VPC starts.

**How.** One gateway and two routes:

| Route table | Used by | IPv4 (already there) | IPv6 (Task 2) |
|---|---|---|---|
| `rt-private-a`, `rt-private-b` | `a-private`, `b-private` | `0.0.0.0/0` to the zone's NAT gateway | `::/0` to `eigw-prod` |
| `rt-public` | `a-public`, `b-public` | `0.0.0.0/0` to `igw-prod` | `::/0` to `igw-prod` |

Each private subnet has its zone's route table from `cloud-design-zones-availability-zones` (`aws_route_table.private`, one per zone), so the route goes into both: `for_each` over the two tables. The public subnets keep the internet gateway for both families, so whatever is placed there with an IPv6 address is reachable from the Internet, as its IPv4 public address is.

```show
title: What the egress-only internet gateway lets through
text: Step through web1 fetching user's page, then user trying to open web1.
simplifies: One request and one reply stand for a whole TCP connection; the zone host and the internet gateway's side are left out.
stage:
  nodes:
    web1: {at: [40, 160], kind: host, label: "2400:6500:1::a"}
    vrouter: {at: [250, 160], kind: router, label: "VPC router"}
    eigw: {at: [470, 160], kind: gateway, label: "eigw-prod"}
    inet: {at: [690, 160], kind: cloud, label: "the Internet"}
    user: {at: [920, 160], kind: host, label: "2001:db8:ffff::10"}
  links: [web1-vrouter, vrouter-eigw, eigw-inet, inet-user]
tables:
  "eigw: connections it saw start inside":
    columns: [inside, outside]
    rows: []
simulate:
  - caption: "web1 opens a connection to user. The private subnets' table sends ::/0 to eigw-prod, and eigw notes the connection."
    send: [{path: [web1, vrouter, eigw, inet, user], label: "GET from ::a", color: "#1c7ed6"}]
    tables: {"eigw: connections it saw start inside": {set: [["2400:6500:1::a", "2001:db8:ffff::10 port 80"]]}}
  - caption: "user's reply comes back to web1's own address. eigw knows the connection, so the reply passes."
    send: [{path: [user, inet, eigw, vrouter, web1], label: "200 OK", color: "#2b8a3e"}]
  - caption: "Now user tries to open a connection to web1. inet routes it to eigw, which has no record of it: dropped, and counted."
    send: [{path: [user, inet, eigw], label: "SYN to ::a", color: "#c92a2a", drop: "started outside"}]
```

**Predict.** After Task 2, `user` tries `curl http://[2400:6500:1::a]/`. Where is that request stopped, and would it make a difference if the `web` security group allowed Transmission Control Protocol (TCP) port 80 from `::/0`?

**Task 2.** On `ctl`, write `/root/cloud/ipv6-edge.tf` with the gateway and both routes, and apply it.

```bash on:ctl
cat > /root/cloud/ipv6-edge.tf <<'TF'
resource "aws_egress_only_internet_gateway" "prod" {
  vpc_id = aws_vpc.prod.id
  tags   = { Name = "eigw-prod" }
}

# a-private and b-private: out to the IPv6 Internet, nothing started from outside comes in; one route in each zone's
# private route table
resource "aws_route" "private_default6" {
  for_each                    = aws_route_table.private
  route_table_id              = each.value.id
  destination_ipv6_cidr_block = "::/0"
  egress_only_gateway_id      = aws_egress_only_internet_gateway.prod.id
}

# a-public and b-public: IPv6 both ways through the internet gateway, as their IPv4 already goes
resource "aws_route" "public_default6" {
  route_table_id              = aws_route_table.public.id
  destination_ipv6_cidr_block = "::/0"
  gateway_id                  = aws_internet_gateway.prod.id
}
TF
cd /root/cloud && tofu apply -auto-approve -input=false -no-color
```

Try it from `web1`, then look at what `vrouter` and `eigw` built:

```bash on:web1
curl -6 -m 5 "http://[2001:db8:ffff::10]/"
```

```bash on:vrouter
ip -6 rule show
ip -6 route show table all | grep "^default"
```

```bash on:eigw
nft list table ip6 eigw
```

```text
  % Total    % Received % Xferd  Average Speed   Time    Time     Time  Current
                                 Dload  Upload   Total   Spent    Left  Speed

  0     0    0     0    0     0      0      0 --:--:-- --:--:-- --:--:--     0
100    16  100    16    0     0   1487      0 --:--:-- --:--:-- --:--:--  1600
hello from user
0:	from all lookup local
10:	from all to 2400:6500:1::/56 lookup main
101:	from all iif eth1 lookup rt-private-a
102:	from all iif eth2 lookup rt-private-b
103:	from all iif eth3 lookup rt-public
104:	from all iif eth4 lookup rt-public
901:	from all iif eth1 blackhole
...
32766:	from all lookup main
default via fe80::2 dev eth5 table rt-public metric 1024 pref medium
default via fe80::2 dev eth8 table rt-private-b metric 1024 pref medium
default via fe80::2 dev eth8 table rt-private-a metric 1024 pref medium
table ip6 eigw {
	chain forward {
		type filter hook forward priority filter; policy accept;
		iifname "eth2" oifname "eth1" ct state established,related accept comment "a reply to what the VPC started"
		iifname "eth2" oifname "eth1" counter packets 0 bytes 0 drop comment "eigw-b2a87612cd3fb04b8: started from outside, dropped"
	}
}
```

### What happened

`web1`'s request left through `eigw` with `web1`'s own address as its source, and `user`'s answer came straight back to it: no translation anywhere, which is the IPv6 way.

The three `default` routes belong to the zones' private route tables (both to `eigw` on `eth8`) and `rt-public` (to `igw` on `eth5`).

On `eigw` the whole gateway is two rules: from the Internet side, a packet that belongs to a connection started inside passes; anything else is counted and dropped.

```quiz
question: "Why can't a NAT gateway do this job for IPv6 in AWS, as it does for IPv4?"
choices:
  - text: "AWS says the egress-only internet gateway is for IPv6 and a NAT gateway is the IPv4 counterpart; with global IPv6 addresses no translation is needed, only the one-way rule"
    correct: true
    why: "The egress-only internet gateway keeps the VM's own address and still lets in only replies."
  - text: "IPv6 can't be filtered statefully"
    why: "It can: the gateway is stateful, as eigw's ct state rule shows."
  - text: "IPv6 packets are too large for a NAT gateway"
    why: "Packet size has nothing to do with it."
```

## Part 3 — Knock from the Internet

**Why.** "Outbound only" is a claim worth testing from the outside, and the gateway's counter shows who stopped the packets. An outside probe just times out, so the counter is where you see the drops.

**How.** `user` tries to open both web servers on port 80, and pings `web1`, about ten times each. Every try should end with nothing: no answer, no refusal. Then read `eigw`'s drop counter.

```show
title: Who stops the knock
text: Step through user's connection attempt and the filters it would meet.
simplifies: The order of filters is drawn along the path; one SYN stands for every attempt, and the network ACL is shown as it is before Task 4 (the default one, which allows all IPv6).
stage:
  nodes:
    user: {at: [920, 160], kind: host, label: "user"}
    inet: {at: [700, 160], kind: cloud, label: "the Internet"}
    eigw: {at: [480, 160], kind: gateway, label: "eigw-prod"}
    vrouter: {at: [260, 160], kind: router, label: "ACL + security group"}
    web1: {at: [40, 160], kind: host, label: "web1"}
  links: [user-inet, inet-eigw, eigw-vrouter, vrouter-web1]
start:
  ports: {eigw:inet: {text: "drops: 0", tone: ok}}
simulate:
  - caption: "user sends a SYN to 2400:6500:1::a. inet's route for a-private's /64 points at eigw."
    send: [{path: [user, inet, eigw], label: "SYN to ::a", color: "#c92a2a", drop: "started outside"}]
    ports: {eigw:inet: {text: "drops: 1", tone: warn}}
  - caption: "user keeps trying, on port 80 and with pings. Every attempt dies at the same rule; the counter grows. The network ACL and web's security group never see them."
    send: [{path: [user, inet, eigw], label: "ping ::a", color: "#c92a2a", drop: "started outside"}]
    ports: {eigw:inet: {text: "drops: 30", tone: warn}}
```

```show
title: The knock, live
text: Real packets on eigw's Internet side while you run the test From the Internet, try to open web1. Each SYN and ping arrives from the Internet; nothing goes back out.
live: {link: "eigw:eth2", filter: ip6 and (tcp port 80 or icmp6)}
```

**Predict.** `curl` on `user` gives up after its timeout instead of reporting "connection refused". What does that tell you about where the request ended, and what would "connection refused" have meant?

**Task 3.** On `user`, try to open the web servers for about 30 seconds:

```bash on:user
for i in $(seq 1 10); do
  for a in 2400:6500:1::a 2400:6500:1:1::a; do
    curl -s -m 2 -o /dev/null "http://[$a]/" && echo "$a open" || echo "$a blocked"
  done
  ping -6 -c 1 -W 1 2400:6500:1::a >/dev/null 2>&1 && echo "ping answered" || echo "ping blocked"
done | sort | uniq -c
```

Then read the counter on `eigw`:

```bash on:eigw
nft list table ip6 eigw | grep "started from outside"
```

```text
     10 2400:6500:1:1::a blocked
     10 2400:6500:1::a blocked
     10 ping blocked
		iifname "eth2" oifname "eth1" counter packets 100 bytes 8480 drop comment "eigw-873fec9a94d22e34a: started from outside, dropped"
```

### What happened

Every attempt was dropped at `eigw`, and the counter says how many packets: each `curl` sends its first packet, the TCP Synchronize (SYN), again before it gives up, which is why there are more packets than tries.

The Predict: a timeout means the packet vanished on the way; "connection refused" would have meant it reached `web1` and `web1`'s operating system answered with a reset, that is, the path was open.

The Predict of Part 2: the request stops at the gateway, so a security group rule allowing port 80 from `::/0` would change nothing for `web1` in this subnet; the same rule in a public subnet, behind the internet gateway, would open the server to the whole IPv6 Internet.

```quiz
question: "web1 fetches user's page, then user, a second later, sends a new connection to web1's port 80 from the same address. Does eigw let it in?"
choices:
  - text: "No: it is a new connection started outside; only packets that belong to the connection web1 started are replies"
    correct: true
    why: "The gateway tracks connections, not addresses. Knowing user's address from an earlier exchange opens nothing."
  - text: "Yes, eigw now trusts user's address"
    why: "Stateful means per connection. Nothing is allowed by address."
  - text: "Yes, for a few minutes"
    why: "Only the existing connection's packets pass, for as long as that connection lives."
```

## Part 4 — A network ACL for the private subnets

**Why.** The gateway decides who may start a connection, not what the VPC may send. Today any process on any server in the private subnets can send anything to any IPv6 address on the Internet.

Since the gateway can't have a security group, the subnet's network ACL narrows the way out: only the Hypertext Transfer Protocol (HTTP) and Hypertext Transfer Protocol Secure (HTTPS) out, and only the replies in.

**How.** A new ACL, `acl-private`, associated with both private subnets (`subnet_ids`), and its rules as separate `aws_network_acl_rule` resources. AWS recommends numbering rules in increments (for example 10 or 100) so you can insert new rules later; the lowest number is evaluated first, the first match wins, and the `*` rule denies the rest:

| Rule | Direction | Protocol | Ports | Range | Why |
|---|---|---|---|---|---|
| 100 | in and out | all | all | `10.32.0.0/12` | the address plan's cloud block: the load balancer, the other zone, the inherited VPCs' routable ranges |
| 105 | in and out | all | all | `2400:6500:1::/56` | IPv6 inside the VPC, such as `web1` to `web2` |
| 115 | in | ICMPv6 type 2 | | `::/0` | Packet Too Big from any router on the way: IPv6 Path Maximum Transmission Unit (MTU) Discovery needs it |
| 120 | in | TCP | 1024-65535 | `::/0` | replies from the Internet to what the servers started (stateless) |
| 120 | out | TCP | 80 | `::/0` | HTTP to the Internet |
| 125 | out | TCP | 443 | `::/0` | HTTPS to the Internet |
| `*` | both | all | all | everything | denied |

Rule 100 matters more than it looks: once the private subnets leave the default ACL, their IPv4 is filtered too, and without it the load balancer's health checks from the public subnets would fail.

Rule 115 is the one people forget. IPv6 routers never fragment, so a router whose next link is too small for a packet drops it and tells the sender with an Internet Control Message Protocol for IPv6 (ICMPv6) Packet Too Big message. It isn't TCP: without rule 115 the `*` rule drops it, and large transfers hang while small ones work.

<details class="deeper"><summary>Going deeper: Packet Too Big, Path MTU Discovery and the IETF's advice</summary>

AWS's page on Path MTU Discovery says "the IPv6 protocol does not support fragmentation in the network". A router that can't forward a packet because the next link's MTU is smaller drops it and sends the sender a Packet Too Big, ICMPv6 type 2, with the MTU that fits; the sender then sends smaller packets (Path MTU Discovery for IPv6, Request for Comments (RFC) 8201).

The message comes from a router somewhere on the path, not from `user`, so no rule about `user`'s ports matches it. When a filter drops it, the sender never learns and keeps sending packets that never arrive: a *black hole*.

RFC 4890, the Internet Engineering Task Force (IETF)'s advice on filtering ICMPv6, lists Packet Too Big under "Traffic That Must Not Be Dropped" (§4.3.1), with Destination Unreachable, Time Exceeded (code 0) and Parameter Problem (codes 1 and 2), and calls it "vital to the correct functioning of Path MTU Discovery" (Appendix A.2).

Rule 115 lets in type 2 only. In this lab, `eigw` still lets in only ICMPv6 that belongs to a connection it saw start (Linux connection tracking calls an error about a known connection *related*), so rule 115 opens nothing new to a scan.

In Terraform an ICMPv6 rule is `protocol = "58"` (ICMPv6's protocol number) with `icmp_type = 2` and `icmp_code = -1` (every code).

</details>

```show
title: A stateless filter at the subnet's edge
text: Step through web1's request with acl-private in place, then a request to a port the ACL doesn't allow.
simplifies: "One request and one reply stand for a TCP connection; the security group and the default ACL of the public subnets are left out. The Packet Too Big step is drawn from user's side: in this lab every link fits a full packet, so no router sends one."
stage:
  nodes:
    web1: {at: [40, 160], kind: host, label: "web1 :43210"}
    vrouter: {at: [260, 160], kind: router, label: "acl-private"}
    eigw: {at: [480, 160], kind: gateway, label: "eigw-prod"}
    user: {at: [720, 160], kind: host, label: "user"}
  links: [web1-vrouter, vrouter-eigw, eigw-user]
tables:
  "acl-private: the rule that matched":
    columns: [packet, direction, rule]
    rows: []
simulate:
  - caption: "web1 sends to user's port 80 from port 43210. Leaving a-private, it runs the outbound rules: 120 (TCP 80 to ::/0) allows it."
    send: [{path: [web1, vrouter, eigw, user], label: "to port 80", color: "#1c7ed6"}]
    tables: {"acl-private: the rule that matched": {set: [["request", "out", "120 allow"]]}}
  - caption: "The reply comes back to port 43210. The ACL remembers nothing, so it needs an inbound rule: 120 (TCP 1024-65535 from ::/0) allows it."
    send: [{path: [user, eigw, vrouter, web1], label: "to port 43210", color: "#2b8a3e"}]
    tables: {"acl-private: the rule that matched": {set: [["reply", "in", "120 allow"]]}}
  - caption: "web1 tries user's port 5201. No outbound rule matches TCP 5201 to ::/0: the * rule denies it at the subnet's edge."
    send: [{from: web1, to: vrouter, label: "to port 5201", color: "#c92a2a", drop: "ACL rule *"}]
    tables: {"acl-private: the rule that matched": {set: [["to 5201", "out", "* deny"]]}}
  - caption: "Suppose a router between user and eigw has a smaller MTU than a full-sized packet web1 sends. It drops the packet and sends web1 an ICMPv6 Packet Too Big. Inbound rule 115 (ICMPv6 type 2 from ::/0) lets it in, and web1 sends smaller packets."
    send: [{path: [user, eigw, vrouter, web1], label: "Packet Too Big", color: "#e8590c"}]
    tables: {"acl-private: the rule that matched": {set: [["Packet Too Big", "in", "115 allow"]]}}
```

**Predict.** After Task 4, `web1` fetches `user`'s page. Which rule numbers does the request match, and which does the reply match? What would happen if you deleted inbound rule 120 and kept everything else? And rule 115 instead?

**Task 4.** On `ctl`, write `/root/cloud/nacl.tf` with the ACL and its rules, and apply it.

```bash on:ctl
cat > /root/cloud/nacl.tf <<'TF'
resource "aws_network_acl" "private" {
  vpc_id     = aws_vpc.prod.id
  subnet_ids = [for s in aws_subnet.private : s.id]
  tags       = { Name = "acl-private" }
}

locals {
  prod_v6 = aws_vpc.prod.ipv6_cidr_block
  # inbound (egress = false) and outbound rules; "-1" is every protocol. 10.32.0.0/12 is the address plan's cloud
  # block: vpc-prod with the load balancer, and the inherited VPCs' routable ranges 10.39.1.0/24 and 10.39.2.0/24.
  # "58" is ICMPv6, and icmp its type: 2 is Packet Too Big, which IPv6 Path MTU Discovery needs (RFC 4890 4.3.1)
  acl_private = {
    in-100  = { rule = 100, egress = false, protocol = "-1", from = 0, to = 0, v4 = "10.32.0.0/12", v6 = null, icmp = null }
    in-105  = { rule = 105, egress = false, protocol = "-1", from = 0, to = 0, v4 = null, v6 = local.prod_v6, icmp = null }
    in-115  = { rule = 115, egress = false, protocol = "58", from = 0, to = 0, v4 = null, v6 = "::/0", icmp = 2 }
    in-120  = { rule = 120, egress = false, protocol = "tcp", from = 1024, to = 65535, v4 = null, v6 = "::/0", icmp = null }
    out-100 = { rule = 100, egress = true, protocol = "-1", from = 0, to = 0, v4 = "10.32.0.0/12", v6 = null, icmp = null }
    out-105 = { rule = 105, egress = true, protocol = "-1", from = 0, to = 0, v4 = null, v6 = local.prod_v6, icmp = null }
    out-120 = { rule = 120, egress = true, protocol = "tcp", from = 80, to = 80, v4 = null, v6 = "::/0", icmp = null }
    out-125 = { rule = 125, egress = true, protocol = "tcp", from = 443, to = 443, v4 = null, v6 = "::/0", icmp = null }
  }
}

resource "aws_network_acl_rule" "private" {
  for_each        = local.acl_private
  network_acl_id  = aws_network_acl.private.id
  rule_number     = each.value.rule
  egress          = each.value.egress
  protocol        = each.value.protocol
  rule_action     = "allow"
  from_port       = each.value.from
  to_port         = each.value.to
  cidr_block      = each.value.v4
  ipv6_cidr_block = each.value.v6
  icmp_type       = each.value.icmp
  icmp_code       = each.value.icmp == null ? null : -1
}
TF
cd /root/cloud && tofu apply -auto-approve -input=false -no-color
```

See the ACL as `vrouter` enforces it, then test both ports from `web1` (`user` runs an iperf3 server on port 5201):

```bash on:vrouter
nft list table inet vpc | grep -E "jump acl_|rule [0-9*]+"
```

```bash on:web1
curl -6 -m 5 "http://[2001:db8:ffff::10]/"
timeout 4 bash -c "exec 3<>/dev/tcp/2001:db8:ffff::10/5201" && echo "5201 open" || echo "5201 blocked"
```

```text
		oifname "eth1" iifname != "eth1" jump acl_213b1f3acd5b81a98_in comment "enters subnet-5553d271a2c33e572 (10.32.0.0/20): acl-213b1f3acd5b81a98 inbound"
...
		ip daddr 10.32.0.0/12 return comment "rule 100 allow: all 10.32.0.0/12"
		ip6 daddr 2400:6500:1::/56 return comment "rule 105 allow: all 2400:6500:1::/56"
		ip6 daddr ::/0 tcp dport 80 return comment "rule 120 allow: TCP 80 ::/0"
		ip6 daddr ::/0 tcp dport 443 return comment "rule 125 allow: TCP 443 ::/0"
		counter packets 4 bytes 320 log prefix "nacl:acl-213b1f3acd5b81a98:out:*" group 2 drop comment "rule *: deny"
		ip saddr 10.32.0.0/12 return comment "rule 100 allow: all 10.32.0.0/12"
		ip6 saddr 2400:6500:1::/56 return comment "rule 105 allow: all 2400:6500:1::/56"
		ip6 saddr ::/0 icmpv6 type packet-too-big return comment "rule 115 allow: ICMPv6 ::/0"
		ip6 saddr ::/0 tcp dport 1024-65535 return comment "rule 120 allow: TCP 1024-65535 ::/0"
		counter packets 0 bytes 0 log prefix "nacl:acl-213b1f3acd5b81a98:in:*" group 2 drop comment "rule *: deny"
  % Total    % Received % Xferd  Average Speed   Time    Time     Time  Current
...
100    16  100    16    0     0    295      0 --:--:-- --:--:-- --:--:--   296
Terminated
hello from user
5201 blocked
```

### What happened

`vrouter` sends every packet that leaves a private subnet through `acl-private`'s outbound rules and every packet that enters one through its inbound rules, lowest number first.

The Predict: the request matches outbound 120, the reply inbound 120; IPv4 and IPv6 rules never match each other's packets. Delete inbound 120 and the request still leaves, `user` still answers, and the reply dies at the subnet's edge: a stateless filter doesn't know the reply belongs to anything.

The connection to 5201 met the outbound `*` rule, and its counter went up.

<details class="deeper"><summary>Going deeper: the Predict, without rule 115</summary>

Small pages like `user`'s would still work, and so would everything in this lab, where every link fits a full packet. A large download over a path with a smaller MTU would stall at the first full-sized packet that met the small link: the router's Packet Too Big would die at the `*` rule, and the sender would keep sending packets too large to arrive.

</details>

```quiz
question: "acl-private's inbound rule 120 allows TCP 1024-65535 from ::/0. Does that let the Internet open connections to high ports on web1?"
choices:
  - text: "Not here: the egress-only internet gateway drops every connection started outside before it reaches the subnet; the ACL alone would let such a SYN in"
    correct: true
    why: "A stateless ACL can't tell a reply from a new connection to a high port. The gateway (and web's security group) still stop new ones; defense in depth means knowing which layer does what."
  - text: "No, network ACLs only let replies in"
    why: "An ACL has no idea what a reply is; it sees protocol, port and range only."
  - text: "Yes, anyone can connect to ports above 1024 now"
    why: "Not through eigw, which drops whatever it didn't see start inside."
```

## The real cloud against what we built

| | AWS | Azure | Google Cloud | This lab |
|---|---|---|---|---|
| IPv6 in the network | optional extra blocks on a VPC that always has IPv4, for example from Amazon's pool | dual-stack virtual networks and subnets; "IPv6-only Virtual Machines ... aren't supported" | dual-stack subnets in custom mode VPC networks, internal Unique Local Address (ULA) or external | `2400:6500:1::/56` from the lab's API |
| subnet size | `/44` to `/64` in steps of `/4` | IPv6 subnets "must be exactly /64" | a `/64` per subnet; each VM interface gets a `/96` | a `/64` per subnet |
| outbound only, for IPv6 | egress-only internet gateway, chosen by a `::/0` route | NAT Gateway StandardV2: IPv6 public addresses for outbound; "doesn't permit unsolicited inbound connections" | internal IPv6 addresses "cannot be routed to the internet"; external ones are reached through the default internet gateway route `::/0`, and firewall rules decide | `eigw`: `ct state established,related` in nftables |
| what filters it | no security group on the gateway; the subnet's network ACL and the instances' security groups | network security groups with IPv6 rules ("ICMPv6 isn't currently supported" in them) | stateful VPC firewall rules; the implied deny ingress rule "blocks all incoming traffic" | security group and network ACL chains on `vrouter` |

## Summary

- IPv6 in a VPC is an extra range next to IPv4, with its own routes and its own filter rules. Running both side by side is
  dual stack.
- An IPv6 address from Amazon's pool is public. Whether the Internet can reach a VM is decided by routes and filters, not by
  the address.
- You gave the VPC a block, cut a subnet range for each subnet from it, and pinged from one web server to the other over IPv6.
- An egress-only internet gateway forwards what the VPC starts and lets in only the replies, with no address translation.
- You tested that claim from outside: every attempt was dropped at the gateway, and its counter went up.
- A network ACL is stateless and filters the whole subnet's edge, so replies need an inbound rule for the client's
  ephemeral ports.
- IPv6 routers never fragment, so an ACL must also let in the Packet Too Big message, or large transfers hang while small
  ones work.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Dual stack | IPv4 and IPv6 side by side on the same network | Concepts for this lab |
| Amazon-provided IPv6 block | a range from Amazon's pool, globally unique and public by default | Concepts for this lab |
| Egress-only internet gateway | a gateway that lets a VPC open IPv6 connections out and lets in only the replies | Concepts for this lab |
| Stateful filter | a filter that remembers connections, so replies pass without a rule of their own | Concepts for this lab |
| Network ACL | a stateless filter at a subnet's edge, read from the lowest rule number, first match wins | Concepts for this lab |
| Ephemeral port | the high port a client sends from and gets the answer back on | Concepts for this lab |
| Packet Too Big | the ICMPv6 message a router sends when a packet doesn't fit its next link | Part 4 |
| Path MTU Discovery | the sender's way of finding the packet size that fits the whole path | Part 4 |

## Verify

```console
labctl check cloud-design-zones-ipv6-dual-stack
```

## Security lens

- **A public address is not an open door, and a private one is not a lock.** Every IPv6 address in `vpc-prod` is globally unique and could be reached from anywhere. What keeps `web1` unreachable is the route to `eigw`, its security group and, since Task 4, its subnet's ACL. Review IPv6 routes and rules with the same care as IPv4 ones; an IPv4-only review misses half of a dual-stack network.
- **Add IPv6 to every filter at the same time as the addresses.** Security groups and network ACLs keep IPv4 and IPv6 rules apart. Adding an IPv6 block to a VPC whose default ACL you never changed allows all IPv6 in that ACL; adding `::/0` to an internet gateway in a subnet whose servers' security groups allow `::/0` opens those servers to the Internet.
- **Know which layer stops what.** In this lab the gateway stops connections started outside, the ACL narrows the subnet's way out to two ports, and the security group still guards each server. The ACL's wide inbound rule for replies is safe only because the gateway is there; move the subnet behind the internet gateway and that rule becomes a hole.
- **Outbound filtering limits what a compromised server can do.** With `acl-private`, a process on `web1` can't reach arbitrary ports on the IPv6 Internet. HTTP and HTTPS stay open, so this is a floor, not a replacement for watching what the servers talk to.

## Further consideration

1. RFC 4890 §4.3.1 also lists Destination Unreachable, Time Exceeded and Parameter Problem as messages not to drop. What does `web1` lose without each (a `traceroute`, a quick failure instead of a timeout)? Which outbound ICMPv6 would it need, if any?
2. The public subnets kept the default ACL, which now allows all IPv6. If Halden gave the load balancer an IPv6 address, which layers would decide who reaches it, and what would you want in a public subnet's ACL?
3. `user` gave up after a timeout, which told you the packet vanished. An internet gateway route plus a security group that rejects nothing explicitly would look the same from outside. How would you find out, from inside the cloud, which layer dropped a connection? (The Cloud inspection module's flow logs tell a security group drop from an ACL drop.)

## Reference

- [AWS, *Enable outbound IPv6 traffic using an egress-only internet gateway*](https://docs.aws.amazon.com/vpc/latest/userguide/egress-only-internet-gateway.html): outbound IPv6 only, stateful, IPv6 only (NAT gateway for IPv4), `::/0` route, IPv6 addresses public by default, no security group on the gateway, network ACL for the subnet (Concepts, Parts 2–4, comparison)
- [AWS, *Enable internet access for a VPC using an internet gateway*](https://docs.aws.amazon.com/vpc/latest/userguide/VPC_Internet_Gateway.html): IPv6 addresses are public by default (Concepts)
- [AWS, *IP addressing for your VPCs and subnets*](https://docs.aws.amazon.com/vpc/latest/userguide/vpc-ip-addressing.html): public and private IPv6 addresses, ULA and GUA ranges through IPAM (Concepts)
- [AWS, *VPC CIDR blocks*](https://docs.aws.amazon.com/vpc/latest/userguide/vpc-cidr-blocks.html): IPv4 required, IPv6 optional, Amazon's pool, the `/56` and `/64` example (Concepts, Part 1, comparison)
- [AWS, *Subnet CIDR blocks*](https://docs.aws.amazon.com/vpc/latest/userguide/subnet-sizing.html): IPv6 subnet sizes `/44` to `/64`, the five reserved addresses, the VPC router's `::1` and `fe80:ec2::1` (Concepts, comparison)
- [AWS, *Control subnet traffic with network access control lists*](https://docs.aws.amazon.com/vpc/latest/userguide/vpc-network-acls.html): stateless, evaluated entering and leaving a subnet, rule order (Concepts, Part 4)
- [AWS, *Custom network ACLs for your VPC*](https://docs.aws.amazon.com/vpc/latest/userguide/custom-network-acl.html): IPv4 and IPv6 rules evaluated separately, the example rules, ephemeral ports by client and 1024-65535 in practice (Concepts, Part 4, Further consideration)
- [AWS, *Default network ACL for a VPC*](https://docs.aws.amazon.com/vpc/latest/userguide/default-network-acl.html): allow all, rule 101 for IPv6 added when the VPC gets an IPv6 block (Concepts, Security lens)
- [AWS, *Path MTU Discovery and network ACLs*](https://docs.aws.amazon.com/vpc/latest/userguide/path_mtu_discovery.html): no fragmentation in the network for IPv6, ICMPv6 Packet Too Big (Part 4, Further consideration)
- [RFC 4291, *IP Version 6 Addressing Architecture*](https://www.rfc-editor.org/rfc/rfc4291.html), §2.5.4 (Global Unicast Address format and the 64-bit interface identifier; Concepts)
- [RFC 4890, *Recommendations for Filtering ICMPv6 Messages in Firewalls*](https://www.rfc-editor.org/rfc/rfc4890.html), §4.3.1: Packet Too Big among the traffic that must not be dropped; Appendix A.2: vital to Path MTU Discovery (Part 4, Further consideration)
- [RFC 8201, *Path MTU Discovery for IP version 6*](https://www.rfc-editor.org/rfc/rfc8201.html): the sender lowers its packet size on a Packet Too Big message (Part 4)
- [Microsoft Learn, *Overview of IPv6 for Azure Virtual Network*](https://learn.microsoft.com/en-us/azure/virtual-network/ip-services/ipv6-overview): dual stack, `/64` subnets, no IPv6-only VMs, network security group IPv6 rules, no ICMPv6 in them (comparison)
- [Microsoft Learn, *What is Azure NAT Gateway?*](https://learn.microsoft.com/en-us/azure/nat-gateway/nat-overview): StandardV2 IPv6 outbound, no unsolicited inbound connections (comparison)
- [Google Cloud, *Subnets*](https://docs.cloud.google.com/vpc/docs/subnets): dual-stack subnets, internal and external IPv6, `/64` per subnet, `/96` per VM interface (comparison)
- [Google Cloud, *Routes*](https://docs.cloud.google.com/vpc/docs/routes): the `::/0` route to the default internet gateway for external IPv6 (comparison)
- [Google Cloud, *VPC firewall rules*](https://docs.cloud.google.com/firewall/docs/firewalls): stateful rules, the implied deny ingress rule (comparison)
- [RFC 1883, *Internet Protocol, Version 6 (IPv6) Specification*](https://www.rfc-editor.org/rfc/rfc1883.html), §1, December 1995: the first IPv6 specification, its authors and the larger address (Introduction, Concepts)
- [Jeff Barr, *New – IPv6 Support for EC2 Instances in Virtual Private Clouds*](https://aws.amazon.com/blogs/aws/new-ipv6-support-for-ec2-instances-in-virtual-private-clouds/), AWS News Blog, December 1, 2016: dual stack in a VPC, why the egress-only internet gateway exists (Introduction, Concepts)
