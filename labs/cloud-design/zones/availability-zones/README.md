# Two zones behind one load balancer: a zone goes down, the service stays up

## Introduction

**Where the module stands.** `cloud-design-primer` told this module's story, including where availability zones
came from (its Introduction and Part 2), and `address-plan` gave `vpc-prod`, a Virtual Private Cloud (VPC), a subnet in each of two zones. This
lab asks what those two zones are for.

**An availability zone is a failure boundary.** Amazon Web Services (AWS) builds each Region out of several Availability Zones, "multiple, isolated locations within each Region" (the Amazon Elastic Compute Cloud (EC2) User Guide). AWS's whitepaper on fault isolation describes a zone as "one or more discrete data centers" with "independent and redundant power infrastructure".

The zones of a Region are "meaningfully distant from each other", up to about 100 kilometers, so that one flood, fire or power cut doesn't take two of them, and yet they are "interconnected with high-bandwidth, low-latency networking".

The point of a zone for a designer: it is the largest piece of a Region you should expect to lose at once while the rest keeps running. Putting servers in two zones is how you plan for that.

**The problem it solves.** Servers in two zones are only half of such a design. Customers need one way in that
reaches both zones, and something has to notice a dead server and stop sending it requests. On AWS that is a load
balancer with a node in every zone it is given, and health checks on its targets; the Concepts below explain both.

**Where this lab fits.** This is the second lab of the `zones` series, after `address-plan`, whose solution it
starts from. It adds a way in from the Internet, a load balancer and a Network Address Translation (NAT) gateway in each zone, and takes zone a
down. `ipv6-dual-stack` comes next and gives the same VPC IPv6.

## Scenario

Halden Outfitters' web shop runs on two web servers in `vpc-prod`, its AWS VPC: `web1` in availability zone `us-east-1a` and `web2` in `us-east-1b`, each in the private subnet the address plan from `cloud-design-zones-address-plan` gave its zone.

Two servers in two zones are only half of a design that survives a zone failure. Nobody on the Internet can reach either of them yet, and if customers were sent straight to `web1`, losing zone a would still take the shop down.

Your job: give `vpc-prod` a way to the Internet for its public subnets, put one internet-facing Application Load Balancer (ALB) in both zones with both web servers behind it, tune how fast it notices a dead server, and then switch zone a off and watch the shop keep answering from zone b.

| Node | Role | Addresses |
|---|---|---|
| `ctl` | you: OpenTofu in `/root/cloud`, `cloud-show`, which prints what the cloud holds | `10.250.0.10` on the provider's control network |
| `api` | the cloud's Application Programming Interface (API): [moto](https://docs.getmoto.org/en/latest/index.html), a mock of the AWS API, and cloudsync, which builds the nodes below from what it holds | `10.250.0.5` |
| `web1`, `web2` | web servers in `a-private` (`us-east-1a`) and `b-private` (`us-east-1b`); each answers `hello from web1` (or `web2`) on port 80 | `10.32.0.10`, `10.32.16.10` |
| `za`, `zb` | the zone hosts: everything in zone a hangs off `za`, everything in zone b off `zb`; from Task 5 each also plays its zone's Network Address Translation (NAT) gateway, `natgw-a` or `natgw-b` | a bridge; the NAT gateways `10.32.240.20`, `10.32.241.20` |
| `vrouter` | `vpc-prod`'s VPC router, run by the cloud | `eth1`, `eth2` toward the zone hosts, `eth3`, `eth4` toward the load balancer, `eth5` the internet gateway |
| `lb` | the load balancer `lb-web` you create in Task 2, as the cloud runs it: one port in each public subnet | `eth1` `10.32.240.10` (zone a), `eth2` `10.32.241.10` (zone b) |
| `igw` | the internet gateway `igw-prod` you create in Task 1 | `eth1` `10.255.10.1` toward `vrouter`, `eth2` `192.0.2.1` toward the Internet; maps `198.51.100.80` and `198.51.100.81` |
| `inet` | the Internet | `192.0.2.0` (`igw`), `203.0.113.1` (`user`'s network) |
| `user` | a customer on the Internet | `203.0.113.10` |

## Before you start

- `cloud-design-zones-address-plan`: the series' first step; this lab starts with its solution applied: the address plan module, `vpc-prod` with a private and a public subnet in each of the two zones, the `web` security group and the web servers' network interfaces.
- `cloud-design-primer`: regions, zones and subnets, if they are new to you.
- `cloud-foundations`: route tables, internet gateways, Network Address Translation (NAT) gateways and security groups.

## Concepts for this lab

<details class="deeper"><summary>Going deeper: zone names and zone IDs</summary>

**Zone names are per account.** `us-east-1a` is a name, not a place. AWS warns that your `us-east-1a` "might not represent the same physical location" as another account's `us-east-1a`. When two accounts must agree on a zone, they use the zone ID (such as `use1-az1`), which AWS calls "a unique and consistent identifier" across all accounts. This lab has one account, so the names are enough.

</details>

**A subnet lives in one zone.** In AWS, "each subnet must reside entirely within one Availability Zone and cannot span zones." That is why `vpc-prod` has two of everything: `a-private` and `b-private` for the web servers, `a-public` and `b-public` for whatever must face the Internet. A server's zone is its subnet's zone. Azure and Google Cloud draw this line differently, as the comparison at the end shows: their subnets span the zones of a region.

**A public subnet is a route, not a setting.** AWS calls a subnet public when it "has a direct route to an internet gateway".

The internet gateway is "a horizontally scaled, redundant, and highly available VPC component": not a box in one zone you could lose with it. For IPv4 it "logically provides the one-to-one NAT" (Network Address Translation) for anything in the VPC with a public address: the inside keeps its private address, and the gateway swaps it for the public one on the way out and back.

A public subnet's route table needs `0.0.0.0/0` to the gateway; the private subnets keep using the VPC's main route table, which has only the VPC's local route, so `web1` and `web2` stay unreachable from the Internet.

**Why this design, and the consequence.** In a VPC a subnet is public or private because of the routes in its route table, not because of a flag on the subnet ([AWS, *Subnet route tables*](https://docs.aws.amazon.com/vpc/latest/userguide/subnet-route-tables.html)).

The catch is implicit association: a subnet you don't explicitly associate with a route table is implicitly associated with the VPC's main route table (AWS, *Subnet route tables*). AWS suggests leaving the main route table in its default state and explicitly associating each new subnet with a custom route table; a subnet with no explicit association uses the main route table, so an internet gateway route there would make it public.

**A load balancer has a node in every zone you give it.** When you enable a zone for a load balancer, "Elastic Load Balancing creates a load balancer node in the Availability Zone" ([*How Elastic Load Balancing works*](https://docs.aws.amazon.com/elasticloadbalancing/latest/userguide/how-elastic-load-balancing-works.html)). An Application Load Balancer needs subnets in at least two zones: "You must select at least two Availability Zone subnets," and "each subnet must be from a different Availability Zone."

It has one Internet Protocol (IP) address "per enabled Availability Zone".

For an internet-facing load balancer, its Domain Name System (DNS) name resolves "to the public IP addresses of the nodes"; customers get one node's address or another's, and each node forwards to the targets, the servers behind it, by their private addresses.

An *internal* load balancer's name resolves to the nodes' private addresses instead. For an Application Load Balancer, AWS requires at least two Availability Zones. The Elastic Load Balancing documentation says that if one zone becomes unavailable or has no healthy targets, the load balancer can route traffic to healthy targets in another.

<details class="deeper"><summary>Going deeper: targets, target groups and listeners</summary>

**Targets and target groups.** The servers behind a load balancer are the *targets* of a *target group*. A target is an instance by ID, or, as here, an IP address (`target_type = "ip"`). A *listener* is the port the load balancer accepts connections on, here port 80 for the Hypertext Transfer Protocol (HTTP), and its default action forwards each request to a target group.

</details>

**Health checks decide who gets requests.** "Each load balancer node checks the health of each target" with the target group's settings: it sends a request to the target's health check path every *interval*, waits up to the *timeout* for an answer, and compares the status code with the *matcher*.

After `UnhealthyThresholdCount` failures in a row the target is out; after `HealthyThresholdCount` successes in a row it is back.

The settings in the table below pull in two directions: shorter intervals and lower thresholds take a failed server out sooner, while longer ones tolerate a brief slow response before a server is taken out. AWS's defaults for instance and IP targets, from *Health checks for Application Load Balancer target groups*:

| Setting | OpenTofu argument | Default | Allowed |
|---|---|---|---|
| `HealthCheckIntervalSeconds` | `interval` | 30 | 5 to 300 |
| `HealthCheckTimeoutSeconds` | `timeout` | 5 | 2 to 120 |
| `HealthyThresholdCount` | `healthy_threshold` | 5 | 2 to 10 |
| `UnhealthyThresholdCount` | `unhealthy_threshold` | 2 | 2 to 10 |
| `Matcher` | `matcher` | 200 | codes from 200 to 499 |

<details class="deeper"><summary>Going deeper: the arithmetic of a failover</summary>

The arithmetic matters for a zone failure. A target that dies just after passing a check keeps being sent requests until it has failed `unhealthy_threshold` checks in a row: with the defaults, about two intervals of 30 seconds, each failed check waiting for its 5-second timeout. While that runs, the requests sent to the dead target fail.

And a target that recovers has to pass `healthy_threshold` checks in a row before it gets requests again: with the defaults, five intervals, about two and a half minutes.

Those are estimates from the settings, not promised times: AWS publishes the settings, not a failover time. Shorter intervals and lower thresholds notice faster, at the cost of more checks and a quicker reaction to one slow answer.

</details>

<details class="deeper"><summary>Going deeper: cross-zone load balancing, and failing open</summary>

**Cross-zone load balancing.** With cross-zone load balancing on, "each load balancer node distributes traffic across the registered targets in all enabled Availability Zones." So the zone a node sends requests to `web2` in zone b as well as to `web1`.

For Application Load Balancers, "cross-zone load balancing is on by default", and it "cannot be changed at the load balancer level"; you can turn it off for one target group with the attribute `load_balancing.cross_zone.enabled`. With it off, each node sends only to the targets in its own zone.

**When every target fails, the load balancer fails open.** This surprises people: when a target group has only unhealthy targets, the load balancer "routes requests to all those targets, regardless of their health status." AWS calls it failing open. The idea is that a health check that fails everywhere at once is more likely broken itself (a wrong path, a security group that blocks the checks) than every server dead together, so sending requests anyway does less harm.

</details>

<details class="deeper"><summary>Going deeper: DNS, zonal shift and static stability</summary>

**DNS and the zone's node.** If a zone has no healthy targets, AWS can take that zone's node out of the load balancer's DNS name: "we remove the IP addresses of the unhealthy zones from the DNS hostname." Clients that looked the name up earlier may keep using the old address until the DNS record's time to live (TTL) of 60 seconds expires.

AWS also offers *zonal shift*, to "shift traffic away from an impaired Availability Zone with a single action"; it is "disabled by default and must be enabled" per load balancer. This lab has no DNS name for the load balancer and no zonal shift: `user` calls the nodes' addresses directly.

**Where zonal shift came from.** Zonal shift was announced as a preview on November 28, 2022. Its authors put recovery first: move traffic away from the failing copy of the application, then look for the cause, which they say reduces the mean time to recovery and the duration of impact on customers ([McCullagh and Suryanarayanan, 2022](https://aws.amazon.com/blogs/networking-and-content-delivery/rapidly-recover-from-application-failures-in-a-single-az/)).

**Static stability.** AWS's whitepaper recommends designs that keep working through a zone failure without having to change anything during it: EC2 instances are "pre-provisioned in the remaining AZs to absorb the load" (AZ: Availability Zone), rather than launched after the failure, which would depend on the provider's control plane (the part that creates, changes and deletes resources; Part 4 defines it) at the worst possible moment. Two servers that can each carry the whole shop, already running, already registered, is that idea at its smallest.

AWS uses the term for its own services too. In a 2019 article Mike Furr, an AWS engineer, describes EC2 as designed on these principles: in a statically stable design the system keeps working when a dependency is impaired, though it may not see updates the dependency should have delivered ([Furr, 2019](https://aws.amazon.com/builders-library/static-stability-using-availability-zones/)).

</details>

<details class="deeper"><summary>What the lab simplifies</summary>

Every cloud-run piece is a lab node that cloudsync programs from what the lab's API (moto) holds. A zone is a *zone host*: `za` is a bridge between `vrouter` and `web1`, so switching it off cuts zone a's server off at once; there is no distance, power or latency between the zones.

The load balancer is one node, `lb`, with one port in each public subnet, so it plays both zone nodes at once. Because `lb` doesn't hang off `za`, zone a's load balancer address keeps answering while zone a is down; on AWS, the zone a node would be in the failed zone too, and DNS would take its address away.

The API gives `lb-web` a DNS name, but nothing in the lab resolves it: the internet gateway maps the nodes' addresses to `198.51.100.80` (zone a) and `198.51.100.81` (zone b), and `user` calls those.

The zone hosts also play the NAT gateways of Part 5, so each goes down with its zone.

</details>

<details class="deeper"><summary>Going deeper: how the lab's load balancer works</summary>

`lb` runs HAProxy, an open-source load balancer, and HAProxy runs the target group's health checks itself: cloudsync turns `interval` into HAProxy's `inter`, `unhealthy_threshold` into `fall`, `healthy_threshold` into `rise` and `timeout` into `timeout check`.

It checks each target once, not once per node. The two nodes share one backend, so the web servers see every request, and every check, from the zone a node's address, `10.32.240.10`.

HAProxy doesn't fail open: with every target down, this lab's load balancer stops forwarding.

**Where HAProxy came from.** Willy Tarreau, a Linux kernel maintainer, released HAProxy 1.0 in 2001 ([Tarreau, *The history of HAProxy*](https://www.haproxy.com/blog/the-history-of-haproxy)), and as of a 2021 interview still guided the project ([HAProxy Technologies, 2021](https://www.haproxy.com/blog/willy-tarreau-on-haproxy-at-its-20-year-anniversary)).

</details>

## Part 1 — A way in for the public subnets

**Why.** The load balancer's nodes will live in `a-public` and `b-public`. Today those subnets are public only by name: they use `vpc-prod`'s main route table, which knows nothing beyond the VPC, and `vpc-prod` has no internet gateway at all.

We create a separate public route table rather than adding the internet gateway to the main route table so that the private subnets—and any future subnet whose association is not yet written—remain unreachable from the Internet by default.

**How.** Four resources, in a new file `edge.tf`:

1. `aws_internet_gateway.prod`, attached to `vpc-prod`, Name tag `igw-prod`.
2. `aws_route_table.public`, a route table of its own for the public subnets, Name tag `rt-public`.
3. `aws_route.public_default`: `0.0.0.0/0` in `rt-public` to the internet gateway.
4. `aws_route_table_association.public`, one per public subnet: each says "this subnet uses `rt-public`" instead of the main route table.

```show
title: Two public subnets, one route table
text: Step through what Task 1 adds to vpc-prod, and which subnets it changes.
simplifies: The zone hosts, the web servers' security group and the load balancer are left out; the main route table is drawn as the private subnets' only route table.
stage:
  nodes:
    apub: {at: [60, 60], kind: switch, label: "a-public 10.32.240.0/24"}
    bpub: {at: [60, 280], kind: switch, label: "b-public 10.32.241.0/24"}
    vrouter: {at: [400, 170], kind: router, label: "VPC router"}
    igw: {at: [700, 170], kind: gateway, label: "igw-prod"}
    inet: {at: [940, 170], kind: cloud, label: "the Internet"}
  links: [apub-vrouter, bpub-vrouter, vrouter-igw, igw-inet]
tables:
  "rt-public":
    columns: [destination, target]
    rows: []
  "subnets: route table":
    columns: [subnet, uses]
    rows:
      - [a-public, main]
      - [b-public, main]
      - [a-private, main]
      - [b-private, main]
simulate:
  - caption: "Before Task 1, every subnet uses vpc-prod's main route table, which holds only the VPC's local route. A packet for the Internet has nowhere to go."
    send: [{from: apub, to: vrouter, label: "to 203.0.113.10", color: "#c92a2a", drop: "no route"}]
  - caption: "Task 1 creates igw-prod and attaches it to vpc-prod. It is a VPC part, not a zone's: one gateway serves both zones."
    ports: {igw:vrouter: {text: "attached", tone: ok}}
  - caption: "rt-public gets the VPC's local route, as every route table does, and 0.0.0.0/0 to igw-prod."
    tables: {"rt-public": {set: [["10.32.0.0/16", "local"], ["0.0.0.0/0", "igw-prod"]]}}
  - caption: "Two associations move a-public and b-public to rt-public. The private subnets stay on the main route table."
    tables: {"subnets: route table": {set: [["a-public", "rt-public"], ["b-public", "rt-public"]]}}
  - caption: "Now a packet from either public subnet to the Internet matches 0.0.0.0/0 and leaves through igw-prod."
    send:
      - {path: [apub, vrouter, igw, inet], label: "to 203.0.113.10", color: "#1c7ed6"}
      - {path: [bpub, vrouter, igw, inet], label: "to 203.0.113.10", color: "#1c7ed6", at: 0.8}
```

**Predict.** After Task 1, could `user` reach `web1`? What would have to be true of `web1` for the internet gateway to carry traffic to it?

**Task 1.** On `ctl`, write `/root/cloud/edge.tf` and apply it.

```bash on:ctl
cat > /root/cloud/edge.tf <<'TF'
resource "aws_internet_gateway" "prod" {
  vpc_id = aws_vpc.prod.id
  tags   = { Name = "igw-prod" }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.prod.id
  tags   = { Name = "rt-public" }
}

resource "aws_route" "public_default" {
  route_table_id         = aws_route_table.public.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.prod.id
}

resource "aws_route_table_association" "public" {
  for_each       = aws_subnet.public
  subnet_id      = each.value.id
  route_table_id = aws_route_table.public.id
}
TF
cd /root/cloud && tofu apply -auto-approve -input=false -no-color
```

<details class="deeper"><summary>Going deeper: what each argument does</summary>

- `vpc_id = aws_vpc.prod.id`: the VPC the gateway is attached to, and the VPC the route table belongs to. `aws_vpc.prod` is the VPC from the series' first step; `.id` is the ID the API gave it (`vpc-…`).
- `tags = { Name = "igw-prod" }`: the Name tag. AWS doesn't need it; this lab's cloudsync uses it to know which node plays the gateway, and it names the route table on `vrouter` after `rt-public`.
- `route_table_id`: which route table the route goes into.
- `destination_cidr_block = "0.0.0.0/0"`: the route's destination, a Classless Inter-Domain Routing (CIDR) range; `0.0.0.0/0` is every IPv4 address, the default route. The VPC's own `10.32.0.0/16` is more specific, so it stays local.
- `gateway_id`: the route's target, the internet gateway.
- `for_each = aws_subnet.public`: one association for each public subnet, keyed `a` and `b` as in the first step's code. `each.value` is that subnet.
- `subnet_id = each.value.id`, `route_table_id = aws_route_table.public.id`: the subnet and the route table it should use from now on.
- `tofu apply -auto-approve -input=false -no-color`: plan and apply in one go without asking (`-auto-approve`), without prompting for missing variables (`-input=false`), and without color codes in the output (`-no-color`).

</details>

Look at what the VPC router built, then at the internet gateway:

```bash on:vrouter
ip rule show
ip route show table rt-public
```

```bash on:igw
nft list table ip igw
```

```text
0:	from all lookup local
10:	from all to 10.32.0.0/16 lookup main
101:	from all iif eth1 lookup rt-main
102:	from all iif eth2 lookup rt-main
901:	from all iif eth1 blackhole
902:	from all iif eth2 blackhole
32766:	from all lookup main
32767:	from all lookup default
default via 10.255.10.1 dev eth5
table ip igw {
	map eip_in {
		type ipv4_addr : ipv4_addr
	}

	map eip_out {
		type ipv4_addr : ipv4_addr
	}
	…
	chain forward {
		type filter hook forward priority filter; policy drop;
		ct state established,related accept
		iifname "eth2" ct status dnat accept comment "inbound, destination is an elastic IP"
		oifname "eth2" ip saddr @eip_out accept comment "outbound, source has an elastic IP"
		counter packets 147 bytes 8820 comment "no public address: dropped"
	}
}
```

### What happened

`vrouter` keeps one Linux routing table per route table in the API and picks it by the port a packet arrived on: that is what `ip rule show` lists.

So far only the web servers' ports, `eth1` and `eth2`, are there, on the main route table (`rt-main`); `rt-public` exists, with its default route to `igw` on `eth5`, and the public subnets' ports join it in Task 2, when the load balancer's nodes appear there.

The Predict: no. `web1` is in a private subnet, whose route table still has no way out, and it has no public address the internet gateway could map; the gateway translates only for addresses something in the VPC has asked to be public. In Task 2 that something is the load balancer.

```quiz
question: "Why does Task 1 create one route table for both public subnets, instead of one per zone?"
choices:
  - text: "A route table belongs to the VPC, not to a zone, and both subnets need the same route to the same internet gateway, which is not in a zone either"
    correct: true
    why: "Zones matter for things that run somewhere: servers and load balancer nodes. The gateway and the route table are VPC-wide, so one of each serves both zones."
  - text: "AWS allows only one route table per VPC besides the main one"
    why: "A VPC can have many route tables; a subnet uses exactly one at a time."
  - text: "Because the two subnets have the same CIDR range"
    why: "They don't: 10.32.240.0/24 and 10.32.241.0/24."
```

## Part 2 — One load balancer, a node in each zone

**Why.** Customers need one thing to call that doesn't depend on one server or one zone. An Application Load Balancer in both public subnets has a node in each zone, and each node forwards to every healthy web server.

With cross-zone load balancing on, each node can send to targets in every enabled zone; turned off for a target group, each node sends only to targets in its own zone, so each zone needs enough targets for its share (AWS: "Plan for enough target capacity across all Availability Zones").

**How.** Everything goes into `lb.tf`:

| Resource | What it is | In this lab |
|---|---|---|
| `aws_security_group.lb` with `lb_in`, `lb_out` | the load balancer's own security group: HTTP in from anywhere, HTTP out to the VPC only | |
| `aws_security_group_rule.web_from_lb` | the web servers accept port 80 from the load balancer's group | redundant in this lab: the first step's `web_in` already allows port 80 from all of `10.32.0.0/16`, which covers the load balancer's nodes; this rule names the load balancer itself |
| `aws_lb.web` | the load balancer `lb-web`, internet-facing, in `a-public` and `b-public` | `lb`: `10.32.240.10` and `10.32.241.10`, public `198.51.100.80` and `198.51.100.81` |
| `aws_lb_target_group.web` | `tg-web`: HTTP on port 80, targets by IP address | |
| `aws_lb_target_group_attachment.web` | one per web server: its private address and port | `10.32.0.10:80`, `10.32.16.10:80` |
| `aws_lb_listener.web` | port 80, forward to `tg-web` | |

```show
title: A request through the zone a node
text: Step through user's requests to the zone a address, with cross-zone load balancing on.
simplifies: One request and one answer stand for each HTTP connection; the internet gateway's translation is shown as one hop, and the VPC router is left out.
stage:
  nodes:
    user: {at: [40, 170], kind: host, label: "203.0.113.10"}
    igw: {at: [250, 170], kind: gateway, label: "igw-prod"}
    lba: {at: [480, 80], kind: server, label: "lb node a 10.32.240.10"}
    lbb: {at: [480, 260], kind: server, label: "lb node b 10.32.241.10"}
    web1: {at: [800, 80], kind: host, label: "web1 zone a"}
    web2: {at: [800, 260], kind: host, label: "web2 zone b"}
  links: [user-igw, igw-lba, igw-lbb, lba-web1, lba-web2, lbb-web1, lbb-web2]
tables:
  "igw: one-to-one map":
    columns: [public, private]
    rows: []
simulate:
  - caption: "Task 2 creates lb-web in both public subnets: one node in each zone. The internet gateway maps each node's address to a public one."
    tables: {"igw: one-to-one map": {set: [["198.51.100.80", "10.32.240.10"], ["198.51.100.81", "10.32.241.10"]]}}
  - caption: "user sends a request to 198.51.100.80. igw translates the destination to node a's private address."
    send: [{path: [user, igw, lba], label: "GET / to .80", color: "#1c7ed6"}]
  - caption: "Node a picks a target from tg-web. The first request goes to web1, in its own zone."
    send:
      - {from: lba, to: web1, label: "GET /", color: "#1c7ed6"}
      - {path: [web1, lba, igw, user], label: "hello from web1", color: "#2b8a3e", at: 1}
  - caption: "The next request goes to web2: with cross-zone load balancing, node a uses the targets in every enabled zone."
    send:
      - {path: [user, igw, lba, web2], label: "GET /", color: "#1c7ed6"}
      - {path: [web2, lba, igw, user], label: "hello from web2", color: "#2b8a3e", at: 2}
```

**Predict.** `user` sends six requests to `198.51.100.80`, the zone a node. Which web servers answer? Would it be different with cross-zone load balancing off?

**Task 2.** On `ctl`, write `/root/cloud/lb.tf` and apply it.

```bash on:ctl
cat > /root/cloud/lb.tf <<'TF'
resource "aws_security_group" "lb" {
  name   = "lb"
  vpc_id = aws_vpc.prod.id
}

resource "aws_security_group_rule" "lb_in" {
  security_group_id = aws_security_group.lb.id
  type              = "ingress"
  protocol          = "tcp"
  from_port         = 80
  to_port           = 80
  cidr_blocks       = ["0.0.0.0/0"]
}

resource "aws_security_group_rule" "lb_out" {
  security_group_id = aws_security_group.lb.id
  type              = "egress"
  protocol          = "tcp"
  from_port         = 80
  to_port           = 80
  cidr_blocks       = [aws_vpc.prod.cidr_block]
}

resource "aws_security_group_rule" "web_from_lb" {
  security_group_id        = aws_security_group.web.id
  type                     = "ingress"
  protocol                 = "tcp"
  from_port                = 80
  to_port                  = 80
  source_security_group_id = aws_security_group.lb.id
}

resource "aws_lb" "web" {
  name               = "lb-web"
  load_balancer_type = "application"
  internal           = false
  subnets            = [for s in aws_subnet.public : s.id]
  security_groups    = [aws_security_group.lb.id]
}

resource "aws_lb_target_group" "web" {
  name        = "tg-web"
  port        = 80
  protocol    = "HTTP"
  target_type = "ip"
  vpc_id      = aws_vpc.prod.id
  health_check {
    path = "/"
  }
}

resource "aws_lb_target_group_attachment" "web" {
  for_each         = aws_network_interface.web
  target_group_arn = aws_lb_target_group.web.arn
  target_id        = each.value.private_ip
  port             = 80
}

resource "aws_lb_listener" "web" {
  load_balancer_arn = aws_lb.web.arn
  port              = 80
  protocol          = "HTTP"
  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.web.arn
  }
}
TF
cd /root/cloud && tofu apply -auto-approve -input=false -no-color
```

<details class="deeper"><summary>Going deeper: what each argument does</summary>

The rule `web_from_lb` names a security group as its source instead of a range. A request from the load balancer arrives from one of its nodes' private addresses, and those can change; "anything in group `lb`" stays right whatever addresses the nodes have.

- Security group `lb`: `name` is the group's name in the VPC `vpc_id`. A new group made this way has no rules of its own; each rule is a separate `aws_security_group_rule`.
- In each rule: `security_group_id` is the group the rule belongs to; `type` is `ingress` (traffic arriving) or `egress` (traffic leaving); `protocol = "tcp"` with `from_port` and `to_port` 80 is the range of ports, here just port 80; `cidr_blocks` is where traffic may come from (ingress) or go to (egress). `lb_in` lets the whole Internet (`0.0.0.0/0`) open port 80; `lb_out` lets the load balancer talk only to port 80 inside the VPC (`aws_vpc.prod.cidr_block`, `10.32.0.0/16`), which covers both forwarded requests and health checks.
- `source_security_group_id = aws_security_group.lb.id` in `web_from_lb`: instead of a range, "from any network interface in group `lb`". A security group is stateful, so the answers go back without a rule of their own.
- `aws_lb.web`: `name` is the load balancer's name, `lb-web`; `load_balancer_type = "application"` makes it an Application Load Balancer, which works on HTTP requests; `internal = false` makes it internet-facing, with public addresses; `subnets` lists one subnet per zone it should have a node in, here every public subnet (`[for s in aws_subnet.public : s.id]` is the list of their IDs); `security_groups` is the group its nodes are in.
- `aws_lb_target_group.web`: `name` is `tg-web`; `port` and `protocol` are where and how it sends requests to its targets (HTTP to port 80); `target_type = "ip"` means targets are registered by IP address; `vpc_id` is the VPC its targets are in. The `health_check` block sets only `path = "/"`, the page each health check asks for; the rest is left to defaults for now. Part 3 sets them all.
- `aws_lb_target_group_attachment.web`: one per web server. `for_each = aws_network_interface.web` walks the two network interfaces from the first step (`web1` and `web2`); `target_group_arn` is the group they join (an Amazon Resource Name (ARN), AWS's full ID); `target_id = each.value.private_ip` registers the interface's private address; `port = 80` is the port requests go to.
- `aws_lb_listener.web`: `load_balancer_arn` is the load balancer it belongs to; `port = 80` and `protocol = "HTTP"` are what it accepts; the `default_action` with `type = "forward"` sends every request to `target_group_arn`, `tg-web`.

</details>

From the Internet, ask each node a few times:

```bash on:user
for i in 1 2 3 4 5 6; do curl -s -m 3 http://198.51.100.80/; done
for i in 1 2 3 4; do curl -s -m 3 http://198.51.100.81/; done
```

`curl -s` prints only the page, without a progress meter; `-m 3` gives up after 3 seconds. Then look at what `lb` runs:

```bash on:lb
cat /etc/haproxy/cs-lb-web.cfg
```

```text
hello from web1
hello from web2
hello from web1
hello from web2
hello from web1
hello from web2
hello from web1
hello from web2
hello from web1
hello from web2
global
  stats socket /run/haproxy-cs-lb-web.sock mode 600 level admin
defaults
  timeout connect 5s
  timeout client 60s
  timeout server 60s
frontend lb-web-80-us-east-1a
  bind 10.32.240.10:80
  mode http
  default_backend tg-web
  …
backend tg-web
  mode http
  balance roundrobin
  source 10.32.240.10
  option httpchk GET /
  http-check expect status 200
  timeout check 5s
  default-server inter 30s fall 3 rise 3
  server 10.32.16.10 10.32.16.10:80 check
  server 10.32.0.10 10.32.0.10:80 check
frontend lb-web-80-us-east-1b
  bind 10.32.241.10:80
  …
```

### What happened

Both addresses answer, and both servers answer through each of them: a request to the zone a node reaches `web2` in zone b as readily as `web1`. That is cross-zone load balancing, which an Application Load Balancer has on by default.

The Predict: with cross-zone load balancing off, the zone a node would send only to `web1` and the zone b node only to `web2`; the shop would still survive a zone failure, but only once clients stopped using the failed zone's node, which on AWS is DNS's job.

<details class="deeper"><summary>Going deeper: reading the HAProxy configuration</summary>

In HAProxy's terms, `tg-web` is a *backend* with one `server` line per target, each with `check` (health-checked), and each zone's node is a *frontend* bound to that node's private address. The `default-server` line holds the health check settings `lb.tf` left out: every 30 seconds, out after 3 failures, back after 3 successes, each check waiting 5 seconds.

That is what the lab's API holds for them, not the 5 and 2 AWS documents as its own defaults; Part 3 sets every value, so the difference stops mattering.

</details>

```quiz
question: "web_from_lb allows port 80 from group lb, not from the public subnets' range 10.32.240.0/23. What does that gain?"
choices:
  - text: "It stays right whichever addresses the load balancer's nodes have, and it matches only the load balancer, not anything else someone later puts in the public subnets"
    correct: true
    why: "A group as a source matches the network interfaces in that group, whatever their addresses. A range matches everything in it."
  - text: "It is faster: the VPC router checks groups before ranges"
    why: "There is no speed difference to design around; the gain is in what the rule means."
  - text: "Nothing; it is the same rule written differently"
    why: "It isn't: a range would also admit any other server placed in the public subnets."
```

## Part 3 — Health checks you can count on

**Why.** `tg-web` checks every 30 seconds and wants 3 results in a row either way: a dead target keeps getting requests for over a minute, and a repaired one waits as long before it gets any. For a shop, faster is better, within reason.

If every target fails its health check at the same time, an Application Load Balancer fails open and sends requests to all targets regardless of health ([AWS, *Health checks for Application Load Balancer target groups*](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/target-group-health-checks.html)).

**How.** Fill in the target group's `health_check` block:

| Argument | Value | Meaning |
|---|---|---|
| `path` | `"/"` | the page each check asks for (as before) |
| `interval` | `5` | seconds between checks: the lowest AWS allows |
| `timeout` | `2` | seconds to wait for an answer before the check counts as failed: also the lowest AWS allows |
| `healthy_threshold` | `2` | successes in a row before an out-of-service target is back |
| `unhealthy_threshold` | `2` | failures in a row before a target is taken out |
| `matcher` | `"200"` | the HTTP status codes that count as healthy |

```show
title: Two failures out, two successes back
text: Step through tg-web's checks of web1 with the new settings, when web1 stops answering and comes back.
simplifies: The checks of web2 are left out; check times are rounded to the 5-second interval.
stage:
  nodes:
    lb: {at: [80, 170], kind: server, label: "lb-web"}
    vrouter: {at: [420, 170], kind: router, label: "VPC router"}
    web1: {at: [760, 170], kind: host, label: "web1 10.32.0.10"}
  links: [lb-vrouter, vrouter-web1]
start:
  ports: {lb:vrouter: {text: "web1 UP", tone: ok}}
tables:
  "tg-web: web1":
    columns: [time, check, state]
    rows: []
simulate:
  - caption: "Every 5 seconds lb asks web1 for / and gets 200 OK within the 2-second timeout. web1 is healthy."
    send:
      - {path: [lb, vrouter, web1], label: "GET /", color: "#1c7ed6"}
      - {path: [web1, vrouter, lb], label: "200", color: "#2b8a3e", at: 1.2}
    tables: {"tg-web: web1": {set: [["0 s", "200", "UP"]]}}
  - caption: "web1 stops answering. The next check gets nothing in 2 seconds: one failure. web1 still gets requests."
    send: [{path: [lb, vrouter, web1], label: "GET /", color: "#c92a2a", drop: "no answer"}]
    ports: {lb:vrouter: {text: "web1 UP 1/2", tone: warn}}
    tables: {"tg-web: web1": {set: [["5 s", "failed", "UP 1/2"]]}}
  - caption: "The second check in a row fails: unhealthy_threshold is reached, and lb takes web1 out. Only web2 gets requests now."
    send: [{path: [lb, vrouter, web1], label: "GET /", color: "#c92a2a", drop: "no answer"}]
    ports: {lb:vrouter: {text: "web1 DOWN", tone: bad}}
    tables: {"tg-web: web1": {set: [["10 s", "failed", "DOWN"]]}}
  - caption: "web1 answers again. One success is not enough: healthy_threshold is 2."
    send:
      - {path: [lb, vrouter, web1], label: "GET /", color: "#1c7ed6"}
      - {path: [web1, vrouter, lb], label: "200", color: "#2b8a3e", at: 1.2}
    ports: {lb:vrouter: {text: "web1 DOWN 1/2", tone: warn}}
    tables: {"tg-web: web1": {set: [["40 s", "200", "DOWN 1/2"]]}}
  - caption: "The second success in a row puts web1 back into service."
    send:
      - {path: [lb, vrouter, web1], label: "GET /", color: "#1c7ed6"}
      - {path: [web1, vrouter, lb], label: "200", color: "#2b8a3e", at: 1.2}
    ports: {lb:vrouter: {text: "web1 UP", tone: ok}}
    tables: {"tg-web: web1": {set: [["45 s", "200", "UP"]]}}
```

**Predict.** With the defaults (30 seconds, out after 2, back after 5), about how long would a dead `web1` keep getting requests, and how long would a repaired `web1` wait before it got any? Work out both for the new settings too.

**Measure it.** Before Task 3, press **Run** in **Experiments → Runs**: zone a goes dark from 3 s to 45 s while `user` asks once a second. Pin it, do Task 3, run again, and compare.

**Task 3.** On `ctl`, replace the `health_check` block's one line in `lb.tf` with the full set, and apply it:

```bash on:ctl
cd /root/cloud
sed -i 's|^    path = "/"$|    path                = "/"\n    interval            = 5\n    timeout             = 2\n    healthy_threshold   = 2\n    unhealthy_threshold = 2\n    matcher             = "200"|' lb.tf
sed -n '/resource "aws_lb_target_group" "web"/,/^}/p' lb.tf
tofu apply -auto-approve -input=false -no-color
```

<details class="deeper"><summary>Going deeper: the timing, and the sed command</summary>

With these values, a dead target is out after two failed checks, each waiting for its 2-second timeout, 5 seconds apart: roughly 10 to 15 seconds, depending on where in the interval the failure falls. A recovered one is back after two good checks, about 5 to 10 seconds. The cost is more checks: every target gets one every 5 seconds from every load balancer node.

`sed -i` edits the file in place. Its script `s|old|new|` substitutes: the old text is the line `    path = "/"` exactly (`^` is the start of the line, `$` its end), and the new text is six lines, separated by `\n`, each indented by four spaces like the line it replaces. The `|` characters only separate the parts, so the `/` in `"/"` needs no escaping.

The second `sed -n '/A/,/B/p'` prints only the lines from the target group's first line to the next line that is just `}`, so you can see the result before applying it. You can edit the file in an editor instead; what matters is the block.

</details>

```bash on:lb
grep default-server /etc/haproxy/cs-lb-web.cfg
```

```text
resource "aws_lb_target_group" "web" {
  name        = "tg-web"
  port        = 80
  protocol    = "HTTP"
  target_type = "ip"
  vpc_id      = aws_vpc.prod.id
  health_check {
    path                = "/"
    interval            = 5
    timeout             = 2
    healthy_threshold   = 2
    unhealthy_threshold = 2
    matcher             = "200"
  }
}
…
  default-server inter 5s fall 2 rise 2
```

### What happened

The apply changed only `tg-web`'s health check settings, and cloudsync rewrote HAProxy's configuration from the API: `inter 5s fall 2 rise 2`, and `timeout check 2s`.

The Predict: with AWS's documented defaults, a dead `web1` is checked every 30 seconds and needs 2 failures, so it keeps getting its share of requests for about a minute or more; a repaired one needs 5 good checks, about two and a half minutes.

With the new settings: roughly 10 to 15 seconds out, 5 to 10 seconds back. These are arithmetic from the settings, not times AWS promises; Part 4 measures them here.

```quiz
question: "Why not set unhealthy_threshold to 1, so a target is out after a single failed check?"
choices:
  - text: "AWS doesn't allow it: the lowest threshold is 2. One check lost to a brief network hiccup or a slow answer would otherwise take a healthy server out"
    correct: true
    why: "UnhealthyThresholdCount ranges from 2 to 10. Two in a row is the fastest reaction AWS offers, and it filters out a single bad check."
  - text: "A threshold of 1 would make the load balancer fail open"
    why: "Failing open is about every target being unhealthy at once, not about the threshold."
  - text: "It would double the number of health checks"
    why: "The interval sets how often checks run; the threshold only says how many results count."
```

## Part 4 — Zone a goes down

**Why.** If the design is right, customers keep getting pages, from `web2`, while zone a is gone, and `web1` comes back into service on its own when zone a returns, with nothing changed in the code or the API.

That independence from the control plane (the part of a service that creates, changes and deletes resources; the data plane is the part that does the service's main work; [AWS, *Control planes and data planes*](https://docs.aws.amazon.com/whitepapers/latest/aws-fault-isolation-boundaries/control-planes-and-data-planes.html)) is the heart of **static stability** ([AWS, *Static stability*](https://docs.aws.amazon.com/whitepapers/latest/aws-fault-isolation-boundaries/static-stability.html)): AWS says data planes are simpler than control planes, with fewer dependencies, so broad failures are statistically less likely there ([AWS, *Control planes and data planes*](https://docs.aws.amazon.com/whitepapers/latest/aws-fault-isolation-boundaries/control-planes-and-data-planes.html)).

Letting Auto Scaling replace lost instances would depend on the EC2 control plane, so instances are pre-provisioned in the remaining zones instead. Pre-provisioning enough capacity in zone b ahead of time means no control-plane call is needed for failover.

**How.** Switch zone a off by taking both of `za`'s ports down: everything in zone a loses its network at once, as if the zone's buildings lost power. Leave it down for longer than two health check intervals (more than 10 seconds), watch, then bring it back. Two ways to do it:

- In the viewer, power `za` off (**⏻ Power off** in the Faults menu on the map), and **Restore** it later.
- Or from `za`'s terminal, as below.

While zone a is down, watch what `user` gets and what the load balancer thinks of each target.

```show
title: Zone a goes dark
text: Step through zone a going down and coming back, as the load balancer sees it.
simplifies: The internet gateway and the VPC router are left out. In this lab the load balancer node is not behind za, so its zone a address keeps answering; on AWS the zone a node would be lost too, and DNS would stop handing out its address.
stage:
  nodes:
    user: {at: [40, 170], kind: host, label: "user"}
    lb: {at: [300, 170], kind: server, label: "lb-web"}
    za: {at: [580, 70], kind: switch, label: "zone a"}
    zb: {at: [580, 270], kind: switch, label: "zone b"}
    web1: {at: [860, 70], kind: host, label: "web1"}
    web2: {at: [860, 270], kind: host, label: "web2"}
  links: [user-lb, lb-za, za-web1, lb-zb, zb-web2]
start:
  ports: {lb:za: {text: "web1 UP", tone: ok}, lb:zb: {text: "web2 UP", tone: ok}}
tables:
  "lb: show stat":
    columns: [target, status, chkdown]
    rows:
      - [web1, UP, "0"]
      - [web2, UP, "0"]
simulate:
  - caption: "Zone a loses power: both of za's links go down. web1 is unreachable, but lb doesn't know yet."
    links: {za:lb: down, za:web1: down}
  - caption: "lb's next check of web1 gets no answer in 2 seconds: one failure, UP 1/2. Until the second, web1 still counts as UP, and a request lb picks it for can't reach it."
    send: [{path: [lb, za], label: "health check", color: "#c92a2a", drop: "zone down"}]
    ports: {lb:za: {text: "web1 UP 1/2", tone: warn}}
    tables: {"lb: show stat": {set: [[web1, "UP 1/2", "0"]]}}
  - caption: "The second failed check, about 15 seconds after the zone went down in the capture: lb takes web1 out, and chkdown counts one transition to down."
    ports: {lb:za: {text: "web1 DOWN", tone: bad}}
    tables: {"lb: show stat": {set: [[web1, DOWN, "1"]]}}
  - caption: "Every request now goes to web2. The shop answers; the customers never learn zone a is gone."
    send:
      - {path: [user, lb, zb, web2], label: "GET /", color: "#1c7ed6"}
      - {path: [web2, zb, lb, user], label: "hello from web2", color: "#2b8a3e", at: 1}
  - caption: "Zone a comes back. One good check is not enough: web1 is DOWN 1/2."
    links: {za:lb: up, za:web1: up}
    ports: {lb:za: {text: "web1 DOWN 1/2", tone: warn}}
    tables: {"lb: show stat": {set: [[web1, "DOWN 1/2", "1"]]}}
  - caption: "The second good check, about 8 seconds after zone a returned: web1 is UP again and gets requests, with nothing changed in the API."
    ports: {lb:za: {text: "web1 UP", tone: ok}}
    tables: {"lb: show stat": {set: [[web1, UP, "1"]]}}
```

```show
title: Health checks into zone a, live
text: After Task 2, real packets on web1's link in zone a, za to web1. The load balancer's health checks arrive every interval without any test; when zone a goes down they stop, and they come back with it.
live: {link: "za:eth2", filter: tcp port 80, after: 3}
```

**Predict.** While zone a is down, `user` sends requests to `198.51.100.80`, the zone a node's address. Do they get answers in this lab? Would they on AWS, and what would AWS do about that address?

**Task 4.** Take zone a down, on `za`:

```bash on:za
ip link set eth2 down; ip link set eth1 down; date +%T
```

`ip link set <port> down` takes a port down; `eth1` faces `vrouter`, `eth2` faces `web1`. `date +%T` prints the time, so you can tell how long the load balancer took. At once, on `lb`, watch both targets for 12 seconds:

```bash on:lb
for t in 1 2 3 4 5 6; do date +%T; echo "show stat" | socat - /run/haproxy-cs-lb-web.sock | awk -F, '$1=="tg-web" && $2 ~ /^10\./ {print "  ", $2, $18, $23, $24}'; sleep 2; done
```

<details class="deeper"><summary>Going deeper: the show stat command</summary>

HAProxy's statistics socket answers `show stat` with one comma-separated line per frontend, backend and server. `socat - <socket>` connects your terminal (`-`, standard input and output) to that socket, and `echo "show stat" |` sends the one command.

`awk -F,` splits each line at the commas; it keeps the lines whose 1st field, `pxname`, is `tg-web` and whose 2nd, `svname`, starts with `10.` (the servers, not the backend's own line), and prints four fields: `svname` (the target's address), `status` (18th: `UP`, `DOWN`, or `UP 1/2` while a target has failed one check of the two it may), `chkdown` (23rd, "number of `UP->DOWN` transitions") and `lastchg` (24th, seconds since the last change).

The loop prints them every 2 seconds (`sleep 2`), six times.

</details>

Then, from the Internet:

```bash on:user
for i in 1 2 3 4 5 6; do curl -s -m 3 http://198.51.100.80/ || echo "(no answer)"; done
```

`curl ... || echo "(no answer)"` prints a marker when `curl` fails, so a failed request would show up as a line. Now bring zone a back, watch on `lb` again (the same loop, one round longer), and ask from the Internet once more:

```bash on:za
ip link set eth1 up; ip link set eth2 up; date +%T
```

```bash on:lb
for t in 1 2 3 4 5 6 7; do date +%T; echo "show stat" | socat - /run/haproxy-cs-lb-web.sock | awk -F, '$1=="tg-web" && $2 ~ /^10\./ {print "  ", $2, $18, $23, $24}'; sleep 2; done
```

```bash on:user
for i in 1 2 3 4 5 6; do curl -s -m 3 http://198.51.100.80/; done
```

Zone a down at `00:37:01`; the watch on `lb`, then `user`'s requests:

```text
00:37:06
   10.32.16.10 UP 0 200
   10.32.0.10 UP 0 200
00:37:08
   10.32.16.10 UP 0 202
   10.32.0.10 UP 1/2 0 202
…
00:37:14
   10.32.16.10 UP 0 208
   10.32.0.10 UP 1/2 0 208
00:37:16
   10.32.16.10 UP 0 210
   10.32.0.10 DOWN 1 1
hello from web2
hello from web2
hello from web2
hello from web2
hello from web2
hello from web2
```

Zone a up at `00:37:33`; the watch on `lb`, then `user`'s requests:

```text
00:37:35
   10.32.16.10 UP 0 229
   10.32.0.10 DOWN 1 20
00:37:37
   10.32.16.10 UP 0 231
   10.32.0.10 DOWN 1/2 1 22
00:37:39
   10.32.16.10 UP 0 233
   10.32.0.10 DOWN 1/2 1 24
00:37:41
   10.32.16.10 UP 0 235
   10.32.0.10 UP 1 0
…
hello from web1
hello from web1
hello from web1
hello from web1
hello from web1
hello from web1
```

### What happened

Zone a went down at `00:37:01`. Within about 7 seconds `lb` had seen one failed check of `web1` (`UP 1/2`), and by `00:37:16`, about 15 seconds after the failure, the second: `web1` was `DOWN`, `chkdown` 1.

Every request after that went to `web2`, and none failed. The Predict: in this lab `198.51.100.80` kept answering, because `lb` doesn't hang off `za`; on AWS that address belongs to the zone a node, which would be down with its zone, and AWS would take it out of the load balancer's DNS name.

Zone a came back at `00:37:33`; two good checks later, by `00:37:41`, `web1` was `UP` again, with nothing changed in the code or the API.

<details class="deeper"><summary>Going deeper: after zone a returned</summary>

In this capture the next six requests all went to `web1`; how a returning server is worked back in is HAProxy's scheduling, not something the target group sets. The lab's API, asked for target health, still calls both targets `healthy`; only `lb` knows. On `igw`, Part 1's sample showed the two maps of public addresses still empty; since Task 2 they hold the load balancer's two addresses.

</details>

```quiz
question: "Zone a is down and both of tg-web's targets would now fail their checks if web2 also stopped answering. What does an AWS Application Load Balancer do when every target in the group is unhealthy?"
choices:
  - text: "It fails open: it routes requests to all the targets anyway, because a check failing everywhere at once is more often a broken check than every server dead"
    correct: true
    why: "AWS documents it: with only unhealthy targets, requests go to all of them regardless of health. This lab's HAProxy doesn't model that; it stops forwarding."
  - text: "It returns an error page to every client until a target passes a check"
    why: "That is what this lab's HAProxy does, and what Google Cloud's external Application Load Balancer documents (503), but not what AWS's ALB does."
  - text: "It moves the targets to another zone"
    why: "A load balancer never moves servers; it only chooses among the ones registered."
```

## Part 5 — A way out in each zone

**Why.** The web servers must fetch updates from the Internet, while nothing outside may open a connection to them: a NAT gateway's job.

Unlike the internet gateway, a standard (*zonal*) NAT gateway lives in one zone, and if several zones share one whose zone goes down, "resources in the other Availability Zones lose internet access" ([AWS, *NAT gateway basics*](https://docs.aws.amazon.com/vpc/latest/userguide/nat-gateway-basics.html)).

Sharing one NAT gateway to save a second hourly fee quietly couples zone b's outbound connectivity to zone a's survival, and adds data transfer charges for traffic that crosses zones to reach the gateway (AWS, *Pricing for NAT gateways*).

<details class="deeper"><summary>Going deeper: a NAT gateway, its zone and its cost</summary>

A public NAT gateway sits in a public subnet with an elastic IP address. A private subnet's route `0.0.0.0/0` points at it; it rewrites each packet's source to its own private address, and the internet gateway maps that to the elastic IP address. The servers keep their private addresses, and only replies come back in.

"Each NAT gateway is created in a specific Availability Zone and implemented with redundancy in that zone" ([AWS, *NAT gateway basics*](https://docs.aws.amazon.com/vpc/latest/userguide/nat-gateway-basics.html)). AWS's advice: "create a NAT gateway in each Availability Zone, and configure your routing to ensure that resources use the NAT gateway in the same Availability Zone."

Many accounts start with one NAT gateway for the whole VPC, because you pay "for each hour that your NAT gateway is available and each gigabyte of data that it processes" ([AWS, *Pricing for NAT gateways*](https://docs.aws.amazon.com/vpc/latest/userguide/nat-gateway-pricing.html)).

A shared one has a cost of its own: every packet from zone b to zone a's NAT gateway crosses between zones. Among AWS's ways to reduce a NAT gateway's data transfer charges: keep resources that send a lot of traffic across zones in the NAT gateway's zone, or, "Alternatively, create a NAT gateway in each Availability Zone with resources."

The prices are on AWS's pricing pages, not here: one NAT gateway per zone removes both the cross-zone hop and the cross-zone dependency, for a second hourly charge.

**Regional NAT gateways.** AWS now also offers a NAT gateway with regional availability mode, which "automatically expands across Availability Zones based on your workload presence" and needs no public subnet ([AWS, *Regional NAT gateways for automatic multi-AZ expansion*](https://docs.aws.amazon.com/vpc/latest/userguide/nat-gateways-regional.html)). It can take "up to 60 minutes to expand to a new Availability Zone"; until then that zone's traffic is processed across zones.

It doesn't do private NAT, so `cloud-design-zones-overlapping-ranges` would still need zonal ones. This lab builds zonal NAT gateways, the per-zone design AWS describes for them.

</details>

**How.** `egress.tf`, five resources, each `for_each` over the two zones:

| Resource | One per zone | What it does |
|---|---|---|
| `aws_eip.nat` | `eip-natgw-a`, `eip-natgw-b` | the public address the Internet sees for that zone's servers |
| `aws_nat_gateway.zone` | `natgw-a` in `a-public`, `natgw-b` in `b-public` | translates the zone's outbound traffic; its own traffic leaves by `rt-public` |
| `aws_route_table.private` | `rt-private-a`, `rt-private-b` | the zone's private route table, instead of the main one |
| `aws_route.private_default` | `0.0.0.0/0` | to the NAT gateway named by the variable `private_nat`: the same zone's by default |
| `aws_route_table_association.private` | `a-private`, `b-private` | each private subnet uses its zone's table |

```show
title: One NAT gateway for two zones, then one per zone
text: Step through web2's way out with a shared NAT gateway in zone a, zone a failing, and the per-zone design.
simplifies: The VPC router and the internet gateway's translation are drawn as one hop each; the load balancer and the return traffic are left out.
stage:
  nodes:
    web1: {at: [60, 70], kind: host, label: "web1 a-private"}
    web2: {at: [60, 290], kind: host, label: "web2 b-private"}
    vrouter: {at: [330, 180], kind: router, label: "VPC router"}
    nata: {at: [560, 70], kind: gateway, label: "natgw-a a-public"}
    natb: {at: [560, 290], kind: gateway, label: "natgw-b b-public"}
    igw: {at: [800, 180], kind: gateway, label: "igw-prod"}
    inet: {at: [990, 180], kind: cloud, label: "the Internet"}
  links: [web1-vrouter, web2-vrouter, vrouter-nata, vrouter-natb, vrouter-igw, igw-inet]
tables:
  "private route tables":
    columns: [table, "0.0.0.0/0 to"]
    rows:
      - [rt-private-a, natgw-a]
      - [rt-private-b, natgw-a]
simulate:
  - caption: "The cheap design: one NAT gateway, in zone a, for both zones. web2's packets for the Internet cross to zone a, get natgw-a's address, and leave through the internet gateway."
    send:
      - {path: [web2, vrouter, nata], label: "10.32.16.10 > user", color: "#e8590c"}
      - {path: [nata, vrouter, igw, inet], label: "natgw-a > user", color: "#e8590c", at: 1.4}
  - caption: "Zone a goes dark. natgw-a goes with it, and web2 loses the Internet although nothing in zone b failed."
    links: {vrouter:nata: down, web1:vrouter: down}
    send: [{path: [web2, vrouter, nata], label: "10.32.16.10 > user", color: "#c92a2a", drop: "zone a down"}]
  - caption: "The per-zone design: natgw-b in b-public, and rt-private-b sends 0.0.0.0/0 to it."
    links: {vrouter:nata: up, web1:vrouter: up}
    tables: {"private route tables": {set: [[rt-private-b, natgw-b]]}}
  - caption: "Zone a goes dark again. web2's packets never touch zone a: they leave by natgw-b, with natgw-b's own public address."
    links: {vrouter:nata: down, web1:vrouter: down}
    send:
      - {path: [web2, vrouter, natb], label: "10.32.16.10 > user", color: "#1c7ed6"}
      - {path: [natb, vrouter, igw, inet], label: "natgw-b > user", color: "#1c7ed6", at: 1.4}
```

**Predict.** With the per-zone design, zone a goes down. Which of `web1` and `web2` can still fetch from the Internet, and which public address does `user` see for `web2`'s requests?

**Task 5.** On `ctl`, write `/root/cloud/egress.tf` and apply it.

```bash on:ctl
cat > /root/cloud/egress.tf <<'TF'
# which zone's NAT gateway each zone's private subnet uses; the Runs tab's lever changes it
variable "private_nat" {
  type    = map(string)
  default = { a = "a", b = "b" }
}

resource "aws_eip" "nat" {
  for_each = local.zones
  domain   = "vpc"
  tags     = { Name = "eip-natgw-${each.key}" }
}

resource "aws_nat_gateway" "zone" {
  for_each = local.zones
  timeouts {
    create = "3m"
    delete = "3m"
  }
  allocation_id = aws_eip.nat[each.key].id
  subnet_id     = aws_subnet.public[each.key].id
  tags          = { Name = "natgw-${each.key}" }
  depends_on    = [aws_internet_gateway.prod]
}

resource "aws_route_table" "private" {
  for_each = local.zones
  vpc_id   = aws_vpc.prod.id
  tags     = { Name = "rt-private-${each.key}" }
}

resource "aws_route" "private_default" {
  for_each               = local.zones
  route_table_id         = aws_route_table.private[each.key].id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.zone[var.private_nat[each.key]].id
}

resource "aws_route_table_association" "private" {
  for_each       = local.zones
  subnet_id      = aws_subnet.private[each.key].id
  route_table_id = aws_route_table.private[each.key].id
}

output "nat_public_ips" {
  value = { for k, e in aws_eip.nat : k => e.public_ip }
}
TF
cd /root/cloud && tofu apply -auto-approve -input=false -no-color
```

<details class="deeper"><summary>Going deeper: what each argument does</summary>

- The lever: it writes `private_nat = {a = "a", b = "a"}` (or `"b"`) to `/root/cloud/terraform.tfvars`, which every `tofu apply` reads, and applies.
- `variable "private_nat"`: an input of the configuration, here a map from a zone's key to the key of the NAT gateway its private subnet uses. `type = map(string)` says what it holds; `default` is used when nobody sets it (in `terraform.tfvars`, say).
- `for_each = local.zones`: one resource per zone, keyed `a` and `b` (`local.zones` comes from the series' first step: `a = "us-east-1a"`, `b = "us-east-1b"`). `each.key` is `a` or `b`.
- `domain = "vpc"`: an elastic IP address for use in a VPC.
- `allocation_id`: the elastic IP address the NAT gateway gets; `aws_eip.nat[each.key].id` is the zone's own one. Without `connectivity_type` a NAT gateway is public.
- `subnet_id = aws_subnet.public[each.key].id`: the zone's *public* subnet. This decides the NAT gateway's zone.
- `timeouts { create = "3m" ... }`: how long the provider waits for the NAT gateway to be available or gone.
- `depends_on = [aws_internet_gateway.prod]`: create the NAT gateway only after the internet gateway, which its elastic IP address needs.
- `nat_gateway_id = aws_nat_gateway.zone[var.private_nat[each.key]].id`: the route's target. With the default, zone `a`'s table gets `natgw-a` and zone `b`'s `natgw-b`.
- `aws_route_table_association.private`: moves each private subnet from the main route table to its zone's table.
- `output "nat_public_ips"`: prints each zone's public address after the apply (`tofu output nat_public_ips` later).

</details>

Look at what `vrouter` built, try the way out from `web2`, and see the translation on `zb`:

```bash on:vrouter
ip rule show | grep -E "eth1|eth2"
ip route show table rt-private-a
ip route show table rt-private-b
```

```bash on:web2
curl -s -m 3 http://203.0.113.10/
```

```bash on:zb
nft list table ip natgw_natgw
```

From one of the lab's test runs:

```text
101:	from all iif eth1 lookup rt-private-a
102:	from all iif eth2 lookup rt-private-b
340:	from all iif eth1.240 lookup rt-public
341:	from all iif eth2.241 lookup rt-public
901:	from all iif eth1 blackhole
902:	from all iif eth2 blackhole
1140:	from all iif eth1.240 blackhole
1141:	from all iif eth2.241 blackhole
default via 10.32.240.20 dev eth1.240 onlink 
default via 10.32.241.20 dev eth2.241 onlink 
hello from user
table ip natgw_natgw {
	chain prerouting {
		type filter hook prerouting priority raw; policy accept;
		iifname "br0.241" ct zone set 300 comment "the NAT gateway's own conntrack zone"
	}

	chain postrouting {
		type nat hook postrouting priority srcnat; policy accept;
		oifname "br0.241" ip saddr != 10.32.241.20 counter packets 2 bytes 120 masquerade comment "source NAT to the NAT gateway's own address"
	}
}
```

### What happened

Each private subnet's port now looks up its zone's table: `eth1` (`a-private`) uses `rt-private-a`, whose default route goes to `natgw-a` at `10.32.240.20`, and `eth2` (`b-private`) uses `rt-private-b`, to `natgw-b` at `10.32.241.20`.

On `zb`, the `masquerade` counter shows `web2`'s connection rewritten to `natgw-b`'s own address. The internet gateway then maps that to `eip-natgw-b`.

The answer to the Predict: `web2` keeps the Internet, and `user` sees zone b's elastic IP address (`198.51.100.128` in that run, from `tofu output nat_public_ips`). `web1` goes dark with its zone.

<details class="deeper"><summary>Going deeper: how the lab builds a NAT gateway on a zone host</summary>

On AWS a NAT gateway is a managed service in its zone; you never see what runs it. This lab has no node per NAT gateway. The zone host plays it, so it shares the zone's fate: `za` holds `natgw-a`, `zb` holds `natgw-b`.

cloudsync's node agent on the zone host puts the NAT gateway in a Virtual Routing and Forwarding instance (VRF) of its own, `natgw`: a separate routing table, so the NAT gateway's default route to its subnet's router (`10.32.240.1` or `10.32.241.1`) and its translations stay apart from the zone host's own interfaces.

It reaches `vrouter` over the same link as the zone's web server, as a virtual LAN (VLAN): `br0.240` on `za` (VLAN 240 through the zone host's bridge), `eth1.240` on `vrouter`.

When zone a goes dark, that link goes with it. `vrouter` treats `eth1.240` like any other port of `a-public`: its rule sends what comes in there to `rt-public`.

```bash on:za
ip -br addr show vrf natgw
ip route show vrf natgw
```

```text
br0.240@br0      UP             10.32.240.20/24 fe80::a8c1:abff:fe56:8073/64 
default via 10.32.240.1 dev br0.240 
10.32.240.0/24 dev br0.240 proto kernel scope link src 10.32.240.20 
```

</details>

```show
title: web2's requests leave by its zone's NAT gateway, live
text: "After Task 5, real packets on the internet gateway's outside link, igw to inet. Run the test \"web2 fetches a page from the Internet\": the request leaves with zone b's elastic IP address as its source, not web2's private one."
live: {link: "igw:eth2", filter: tcp port 80 and host 203.0.113.10, after: 5}
```

**Measure it.** In **Experiments → Runs**, set **NAT gateway for b-private** to **natgw-a (zone a's, shared)**, **Apply**, **Run** and pin it; then **natgw-b (its own zone)**, **Apply**, **Run**. `web2` fetches `user`'s page once a second while zone a is dark. The same outage measured both ways in one of the lab's test runs (zone a dark for 30 s). First the per-zone design, then both zones on `natgw-a`; each run's tries are summed as answered and failed, then `za` prints when zone a was down:

```text
04:47:00 to 04:47:45: 45 answered
zone a dark 04:46:58 to 04:47:28
04:49:19 to 04:49:41: 10 failed
04:49:42 to 04:50:17: 35 answered
zone a dark 04:49:12 to 04:49:42
```

With a NAT gateway per zone, `web2` answered every one of its 45 tries, all through the outage.

Sharing `natgw-a`, every try failed until zone a came back: ten failures of up to 2 seconds each, then answers again from 04:49:42, the second the links came up. Only the route differed.

```quiz
question: "vpc-prod has one NAT gateway, in us-east-1a, and both private subnets route to it. us-east-1a fails. What happens to the servers in us-east-1b?"
choices:
  - text: "They lose the Internet: the NAT gateway lives in us-east-1a and fails with it, even though nothing in us-east-1b failed"
    correct: true
    why: "AWS: resources in the other zones lose internet access when the NAT gateway's zone is down. A NAT gateway per zone, with each zone routing to its own, removes that dependency."
  - text: "Nothing: a NAT gateway is redundant across the zones of a Region, like the internet gateway"
    why: "The internet gateway is VPC-wide; a NAT gateway is created in one zone and is redundant only within it."
  - text: "AWS moves the NAT gateway to us-east-1b automatically"
    why: "A NAT gateway stays in the subnet, and so the zone, it was created in."
```

## The real cloud against what we built

| | AWS | Azure | Google Cloud | This lab |
|---|---|---|---|---|
| what a zone is | Availability Zones: "one or more discrete data centers" with independent, redundant power, up to about 100 km apart | availability zones: "separated groups of datacenters within a region", each with its own power, cooling and networking | zones: "a deployment area within a region" | a zone host node, `za` or `zb`; no distance |
| zone names | per account (`us-east-1a`); zone IDs (`use1-az1`) are the same in every account | logical zones 1, 2, 3, mapped to physical zones per subscription | (not covered here) | `us-east-1a`, `us-east-1b` |
| a subnet and the zones | a subnet lives in exactly one zone | "Virtual networks and subnets span all availability zones in a region" | subnets "are regional resources" | one subnet per zone, as AWS |
| a load balancer across zones | Application Load Balancer: a node per enabled zone, at least two zones, cross-zone on by default | Standard Load Balancer with a zone-redundant frontend keeps "the same front-end IP address during zone failures" | the global external Application Load Balancer runs on Google Front Ends; backends are instance groups or network endpoint groups, and a regional managed instance group spreads its instances over three zones by default | `lb`: one HAProxy node with a port in each public subnet, always cross-zone |
| health check defaults | interval 30 s, timeout 5 s, healthy after 5, unhealthy after 2, matcher 200 | Load Balancer probe: interval 5 s in the portal, 15 s through the API, a probe threshold; Application Gateway's default probe: interval 30 s, timeout 30 s, unhealthy threshold 3 | interval 5 s, timeout 5 s, healthy and unhealthy thresholds of 2 | what you set: `inter 5s fall 2 rise 2` |
| when every backend fails | fails open: requests go to all targets | Standard Load Balancer: "No new flows are sent to the backend pool"; established Transmission Control Protocol (TCP) flows may continue | external Application Load Balancer returns HTTP `503` | HAProxy stops forwarding (no fail open) |
| a NAT gateway and the zones | a zonal NAT gateway is "created in a specific Availability Zone"; AWS advises one per zone, each zone routing to its own; a regional NAT gateway expands across the zones itself | NAT Gateway Standard: zonal ("deployed to a single availability zone") or no zone; StandardV2 is zone redundant | Cloud NAT: a gateway "in the region of the subnets", a "distributed, software-defined managed service" with no proxy virtual machines | `natgw-a` on `za`, `natgw-b` on `zb`, each in a VRF; a run measures one shared against one per zone |
| moving clients off a zone | DNS drops the zone's node address (TTL 60 s); zonal shift, off by default | the zone-redundant frontend address stays the same | (not covered here) | no DNS; `user` calls the nodes' addresses |

## Summary

- An availability zone is the largest piece of a Region a designer should expect to lose at once, and an AWS subnet lives in
  one zone, so the design has two of everything zonal.
- A subnet is public because its route table has a route to an internet gateway. You gave both public subnets one route
  table with that route, and the private subnets stayed unreachable.
- An Application Load Balancer has a node in every zone you enable. With cross-zone load balancing on, each node sends to
  healthy targets in all of them.
- Health check settings decide how long a dead server keeps getting requests: roughly the interval times the unhealthy
  threshold, plus the timeouts. AWS publishes the settings, not a failover time.
- You took a zone down and read, from the load balancer's own counters, one server going out and coming back while every
  later request was answered from the other zone.
- That is static stability: the second server was already running and registered, so nothing had to change during the
  failure.
- A zonal NAT gateway fails with its zone. You measured it: sharing one cut off the other zone for the whole outage, and one
  per zone lost no request.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Availability zone | an isolated location inside a Region, made of one or more discrete data centers | Concepts for this lab |
| Public subnet | a subnet whose route table has a direct route to an internet gateway | Concepts for this lab |
| Load balancer node | the part of a load balancer in one enabled zone, with an address of its own there | Concepts for this lab |
| Target group | the servers behind a load balancer, with one set of health check settings | Concepts for this lab |
| Listener | the port a load balancer accepts connections on, and what it does with each request | Concepts for this lab |
| Cross-zone load balancing | each node sends to targets in every enabled zone, not only its own | Concepts for this lab |
| Unhealthy threshold | the number of failed checks in a row that takes a target out | Concepts for this lab |
| Fail open | sending requests to all targets when every one of them is unhealthy | Concepts for this lab |
| Static stability | a design that keeps working through a failure without having to change anything during it | Concepts for this lab |
| Zonal NAT gateway | a NAT gateway created in one zone, which fails with that zone | Part 5 |

## Verify

```console
labctl check cloud-design-zones-availability-zones
```

## Security lens

- **Only the load balancer faces the Internet.** The web servers have no public address and their subnets no route to the internet gateway; what the Internet can reach is the load balancer's listener on port 80, and the load balancer reaches the servers only because `web_from_lb` lets its group in. Keep it that way: a "temporary" public address on a web server bypasses every layer the load balancer gives you.
- **Name groups, not ranges, between tiers.** `web_from_lb` admits the load balancer's nodes wherever they are. The first step's `web_in` still allows port 80 from the whole VPC, so anything placed in the public subnets could reach the web servers directly; once the load balancer works, that range rule is the one to remove.
- **Health checks see what customers see, mostly.** A check of `/` that returns 200 says the web server answers, not that the shop works. A deeper health page (that checks the database, say) catches more, and fails more often for reasons that aren't the server's; and if it fails everywhere at once, AWS's load balancer fails open. Decide what "healthy" means on purpose.

## Further consideration

1. Turn cross-zone load balancing off for `tg-web` in your head (`load_balancing.cross_zone.enabled = false`). What does `user` get from `198.51.100.80` while zone a is down, and what on AWS would move customers to the zone b node? How long could clients keep using the old address after AWS took it out of the load balancer's DNS name?
2. AWS's whitepaper recommends pre-provisioning capacity in the remaining zones rather than launching it after a failure. If one web server can carry only 60% of the shop's peak traffic, what does static stability ask of a two-zone design, and what of a three-zone one?

## Reference

- [AWS, *Regions and Zones* (Amazon EC2 User Guide)](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/using-regions-availability-zones.html): Availability Zones as isolated locations within a Region (Introduction)
- [AWS, *Availability Zones* (AWS Fault Isolation Boundaries)](https://docs.aws.amazon.com/whitepapers/latest/aws-fault-isolation-boundaries/availability-zones.html): discrete data centers, independent and redundant power, up to about 100 km apart, low-latency links between zones (Introduction, comparison)
- [AWS, *Static stability* (AWS Fault Isolation Boundaries)](https://docs.aws.amazon.com/whitepapers/latest/aws-fault-isolation-boundaries/static-stability.html) and [*Control planes and data planes*](https://docs.aws.amazon.com/whitepapers/latest/aws-fault-isolation-boundaries/control-planes-and-data-planes.html): capacity pre-provisioned in the remaining zones, avoiding control-plane dependencies during an outage (Concepts, Part 4, Further consideration)
- [AWS, *Subnet route tables*](https://docs.aws.amazon.com/vpc/latest/userguide/subnet-route-tables.html): a subnet is public because of its routes, implicit association with the main route table, and leaving the main route table in its default state (Concepts, Part 1)
- [AWS, *Availability Zone IDs for your AWS resources*](https://docs.aws.amazon.com/ram/latest/userguide/working-with-az-ids.html): zone names per account, zone IDs the same everywhere (Concepts, comparison)
- [AWS, *Subnets for your VPC*](https://docs.aws.amazon.com/vpc/latest/userguide/configure-subnets.html): a subnet in exactly one zone; a public subnet has a direct route to an internet gateway (Concepts, Part 1, comparison)
- [AWS, *Enable VPC internet access using internet gateways*](https://docs.aws.amazon.com/vpc/latest/userguide/VPC_Internet_Gateway.html): horizontally scaled, redundant and highly available; one-to-one NAT for public addresses (Concepts, Part 1)
- [AWS, *How Elastic Load Balancing works*](https://docs.aws.amazon.com/elasticloadbalancing/latest/userguide/how-elastic-load-balancing-works.html): a node per enabled zone, cross-zone load balancing, internet-facing and internal schemes (Concepts, Part 2)
- [AWS, *Application Load Balancers*](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/application-load-balancers.html): at least two zone subnets, one per zone, one address per enabled zone, cross-zone on by default (Concepts, Part 2, comparison)
- [AWS, *Health checks for Application Load Balancer target groups*](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/target-group-health-checks.html): each node checks each target, the settings with their defaults and ranges, fail open (Concepts, Part 3, Part 4, comparison)
- [AWS, *Target groups for your Application Load Balancers*](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/load-balancer-target-groups.html): unhealthy zones' addresses removed from DNS, the 60-second TTL, `load_balancing.cross_zone.enabled` (Concepts, comparison, Further consideration)
- [AWS, *Zonal shift for your Application Load Balancer*](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/zonal-shift.html): shifting traffic away from a zone, disabled by default (Concepts, comparison)
- [Microsoft Learn, *What are availability zones?*](https://learn.microsoft.com/en-us/azure/reliability/availability-zones-overview): separated groups of datacenters, physical and logical zones per subscription, zonal and zone-redundant resources (comparison)
- [Microsoft Learn, *What is Azure Virtual Network?*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-networks-overview): virtual networks and subnets span all zones in a region (comparison)
- [Microsoft Learn, *Reliability in Azure Load Balancer*](https://learn.microsoft.com/en-us/azure/reliability/reliability-load-balancer): zone-redundant frontends keep the same address during zone failures (comparison)
- [Microsoft Learn, *Azure Load Balancer health probes*](https://learn.microsoft.com/en-us/azure/load-balancer/load-balancer-custom-probe-overview): probe interval and threshold, no new flows when all probes are down (comparison)
- [Microsoft Learn, *Application Gateway health monitoring overview*](https://learn.microsoft.com/en-us/azure/application-gateway/application-gateway-probe-overview): the default probe's interval, timeout and unhealthy threshold (comparison)
- [Google Cloud, *Regions and zones*](https://docs.cloud.google.com/compute/docs/regions-zones): a zone as a deployment area within a region; spread resources over zones (comparison)
- [Google Cloud, *Subnets*](https://docs.cloud.google.com/vpc/docs/subnets): subnets are regional resources (comparison)
- [Google Cloud, *Health checks overview*](https://docs.cloud.google.com/load-balancing/docs/health-check-concepts): default interval, timeout and thresholds; `503` when all backends are unhealthy (comparison, Part 4)
- [Google Cloud, *External Application Load Balancer overview*](https://docs.cloud.google.com/load-balancing/docs/https): global mode on Google Front Ends, instance groups and network endpoint groups as backends (comparison)
- [Google Cloud, *Regional MIGs*](https://docs.cloud.google.com/compute/docs/instance-groups/regional-migs): instances spread evenly over three zones by default (comparison)
- [AWS, *NAT gateway basics*](https://docs.aws.amazon.com/vpc/latest/userguide/nat-gateway-basics.html): a NAT gateway is created in one Availability Zone; other zones lose internet access when it fails; one NAT gateway per zone, routed to from the same zone (Part 5, comparison)
- [AWS, *Regional NAT gateways for automatic multi-AZ expansion*](https://docs.aws.amazon.com/vpc/latest/userguide/nat-gateways-regional.html): zonal and regional NAT gateways, expansion to a new zone, no private NAT (Part 5, comparison)
- [AWS, *Pricing for NAT gateways*](https://docs.aws.amazon.com/vpc/latest/userguide/nat-gateway-pricing.html): charged per hour and per gigabyte processed; ways to reduce data transfer charges across zones (Part 5)
- [AWS, *NAT gateways*](https://docs.aws.amazon.com/vpc/latest/userguide/vpc-nat-gateway.html): public NAT gateways in a public subnet with an elastic IP address, private subnets routing to them, no unsolicited inbound connections (Part 5)
- [Microsoft Learn, *What is Azure NAT Gateway?*](https://learn.microsoft.com/en-us/azure/nat-gateway/nat-overview): Standard is zonal, StandardV2 zone redundant (comparison)
- [Microsoft Learn, *Reliability in Azure NAT Gateway*](https://learn.microsoft.com/en-us/azure/reliability/reliability-nat-gateway): zonal and nonzonal NAT gateways in a zone outage (comparison)
- [Google Cloud, *Cloud NAT overview*](https://docs.cloud.google.com/nat/docs/overview): a Cloud NAT gateway per region, distributed and software-defined, no proxy VMs (comparison)
- [HAProxy 2.8, *Management Guide*](https://docs.haproxy.org/2.8/management.html), section 9.1: the `show stat` fields `status`, `chkdown`, `lastchg` and `downtime` (Part 4)
- [Gavin McCullagh and Deepak Suryanarayanan, *Rapidly recover from application failures in a single AZ*](https://aws.amazon.com/blogs/networking-and-content-delivery/rapidly-recover-from-application-failures-in-a-single-az/), AWS Networking & Content Delivery Blog, November 28, 2022: the zonal shift preview and recovery before diagnosis (Concepts)
- [Mike Furr, *Static stability using Availability Zones*](https://aws.amazon.com/builders-library/static-stability-using-availability-zones/), Amazon Builders' Library, 2019: static stability in EC2's own design (Concepts)
- [Willy Tarreau, *The history of HAProxy*](https://www.haproxy.com/blog/the-history-of-haproxy): HAProxy 1.0 released in 2001; author bio (Linux kernel maintainer) (Concepts)
- [HAProxy Technologies, *Willy Tarreau on HAProxy at its 20 year anniversary*](https://www.haproxy.com/blog/willy-tarreau-on-haproxy-at-its-20-year-anniversary), November 2021: he still guides the project (Concepts)
