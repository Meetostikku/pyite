# Two appliances behind a gateway load balancer, with Geneve

## Introduction

**What a gateway load balancer is.** A load balancer for appliances: it puts a fleet of firewalls or other
inspection appliances behind one next hop. Unlike a web load balancer it forwards packets, not requests, and
hands each appliance the original packet inside a tunnel, Generic Network Virtualization Encapsulation
(Geneve) (Amazon Web Services (AWS), *What is a Gateway Load Balancer?*).

**The problem it solves.** With one appliance behind a route, the appliance is a single point of failure, and
capacity has to be planned for the busiest hour. Channy Yun's launch post names that gap: customers had to
over-provision for peak load or scale appliances by hand ([Yun,
2020](https://aws.amazon.com/blogs/aws/introducing-aws-gateway-load-balancer-easy-deployment-scalability-and-high-availability-for-partner-appliances/)).
Spreading flows over several appliances brings its own problem, since each flow has to stay on one of them
both ways; Concepts explains how.

**Where it came from.** AWS released the gateway load balancer in November 2020, a year after ingress
routing, which this module's last lab used; the Introduction of `platform-cloud-vpc-middlebox` tells the
story of both. Its tunnel format was standardized the same month as Request for Comments (RFC) 8926, whose
editors the reading `cloud-inspection-primer` names.

**Where it's used today.** Azure has its own Gateway Load Balancer, with Virtual Extensible LAN (VXLAN)
tunnels, and Google Cloud uses an internal passthrough Network Load Balancer as a next hop ("The real cloud
against what we built", below).

**Where this lab fits.** The fourth of six labs in the series `cloud-inspection-path`, in the module
*Inspection and visibility*. It replaces the single appliance of `cloud-inspection-path-ingress-routing` with
`fw1` and `fw2` behind a load balancer. The next lab, `cloud-inspection-path-inspection-hub`, sends the
traffic between Fenwick Pay's own virtual private clouds (VPCs) through the same two appliances.

## Before you start

- `cloud-inspection-primer`, Parts 2 and 5: why a flow must stay on one appliance, ingress routing, and what a gateway load balancer does.
- `cloud-inspection-path-ingress-routing`: the gateway route table `rt-edge` and `fw1`'s rules, which this lab builds on.
- `platform-cloud-vpc-load-balancers`: listeners, target groups and health checks on an application load balancer.
- nftables tables and connection tracking on a Linux router, as the last lab used them on the first appliance.

## Scenario

In the last lab the internet gateway's route table put `fw1` in front of `web1`'s subnet. It works, but it is one appliance: when `fw1` stops, Fenwick Pay's payment pages stop with it, and `fw2` in zone b sits idle.

The security team now puts both appliances behind a **gateway load balancer** (GWLB) in the inspection VPC, and the web team's route tables name its **endpoint** instead of `fw1`. You build both with OpenTofu, then give both appliances the same policy for the traffic that now reaches them inside the load balancer's Geneve tunnel.

The goal: the Internet reaches `web1` through either appliance, each flow stays on one of them both ways, and Secure Shell (SSH) to `web1` is dropped whichever appliance it lands on.

| Node | Role | Addresses |
|---|---|---|
| `ctl` | you: OpenTofu in `/root/cloud`, `cloud-show` | `10.250.0.10` (provider control network) |
| `api` | the cloud's Application Programming Interface (API): moto, a mock of the real API that stores objects, and cloudsync, which builds the lab's network from them | `10.250.0.5` |
| `inet` | a user on the Internet | `203.0.113.10` |
| `igw` | internet gateway `igw-web` | `203.0.113.1` outside |
| `wrouter`, `web1` | `vpc-web` (`10.30.0.0/16`) and its web server, subnet `web-a` | `web1` `10.30.1.10`, elastic Internet Protocol (IP) address `198.51.100.10` |
| `gwlb` | the gateway load balancer (`eth1`, subnet `gwlb-a`) and its endpoint (`eth2`, subnet `inspect-a`) | `10.50.5.10`; endpoint `10.30.8.20` |
| `irouter`, `fw1`, `fw2` | `vpc-insp` (`10.50.0.0/16`) and its two appliances | `fw1` `10.50.1.10` (zone a), `fw2` `10.50.2.10` (zone b) |
| `hub`, `arouter`, `app1`, `sensor` | the transit gateway, `vpc-app` and the sensor; unchanged here | |

## Concepts for this lab

**A load balancer that forwards packets, not requests.** An application load balancer ends your Transmission Control Protocol (TCP) connection and opens its own. A gateway load balancer doesn't: it works at layer 3, listens for all IP packets on all ports and forwards them to the target group its listener names, using Geneve on User Datagram Protocol (UDP) port 6081, as AWS describes it (AWS, *What is a Gateway Load Balancer?*).

The appliance gets the original packet, the client's address included, inside a Geneve header, and sends it back to the load balancer the same way. Its listener therefore has no port and no protocol.

**Geneve.** Geneve (RFC 8926) is a tunnel over UDP: an outer IP and UDP header to the appliance, a Geneve header with a Virtual Network Identifier (VNI) and optional Type-Length-Value (TLV) options, then the original packet.

AWS puts its own information in TLVs of option class `0x0108`, and appliances must decapsulate them to reach the original packet (AWS, *Target groups for your Gateway Load Balancers*). On Linux, `ip link add … type geneve id <VNI> remote <address>` makes a Geneve device; its default destination port is 6081 (*ip-link(8)*).

**Why Geneve, and not VXLAN.** The load balancer has to tell the appliance more than the packet itself says. AWS's integration blog post explains why: an appliance may serve customers whose address ranges overlap, so with every packet the load balancer sends extra information, such as the endpoint's ID, a flow cookie and an attachment ID, as TLV options. AWS evaluated VXLAN and Generic Routing Encapsulation (GRE) as alternatives, and the post says they "couldn't meet above requirements due to its fixed size fields" ([Kulkarni, 2020](https://aws.amazon.com/blogs/networking-and-content-delivery/integrate-your-custom-logic-or-appliance-with-aws-gateway-load-balancer/)).

Geneve's options are variable: RFC 8926 gives them a length field and a 16-bit Option Class, the namespace for an option's type (AWS's is 0x0108), and a critical bit; a receiver that doesn't recognize a critical option must drop the packet ([RFC 8926 §3.5](https://www.rfc-editor.org/rfc/rfc8926.html#section-3.5)).

The same RFC warns that Geneve "does not have any inherent security mechanisms" (§6): the tunnel is only as private as the network that carries it.

**Endpoint and endpoint service.** The load balancer lives in the security team's VPC; the web team's route tables can't name it there. The security team offers it as a **VPC endpoint service**; the web team creates a **gateway load balancer endpoint**, a VPC endpoint in a subnet of its own VPC, and routes to it (AWS, *What is a Gateway Load Balancer?*).

The endpoint and the application servers must be in different subnets; here the endpoint is in `inspect-a`, `web1` in `web-a`. With `acceptance_required = false`, the endpoint service accepts endpoint connections without the owner's approval (Terraform AWS provider, *aws_vpc_endpoint_service*).

**Flow stickiness.** A load balancer in front of stateful appliances must send every packet of a flow, both ways, to the same one. A gateway load balancer keeps flow stickiness by 5-tuple by default (source and destination address and port, and protocol), or by 3-tuple or 2-tuple (AWS, *What is a Gateway Load Balancer?*). A new connection from the same client has a new source port, so it is hashed again and may go to the other appliance.

**Why stickiness belongs to the load balancer.** Routing alone can spread traffic over several next hops, but it doesn't promise that a reply takes the same one. Channy Yun's launch post presents the gateway load balancer as doing "what protocols like Equal Cost Multiple Path Routing (ECMP) cannot": both directions of a flow over the same route, to the same appliance ([Yun, 2020](https://aws.amazon.com/blogs/aws/introducing-aws-gateway-load-balancer-easy-deployment-scalability-and-high-availability-for-partner-appliances/)).

The work is split: the load balancer is "a packet-in/packet-out service" that keeps no application state and does no Transport Layer Security (TLS) decryption, which stays with the appliances (Kulkarni, 2020). For TCP and UDP it picks a healthy appliance by a 5-tuple hash and sends every packet of the flow, both ways, to it.

**Health checks and failover.** The load balancer checks each target with TCP (the default), Hypertext Transfer Protocol (HTTP) or HTTP Secure (HTTPS); the defaults are port 80, every 10 seconds, healthy after 5 successes and unhealthy after 2 failures.

New flows go to a healthy target. Existing flows stay with their target by default, healthy or not, until they time out or are reset; the target group's `target_failover` setting, `no_rebalance` by default or `rebalance`, changes that (AWS, *Health checks for your target groups*; *Target groups for your Gateway Load Balancers*).

**Why existing flows stay by default.** AWS's reason for the default is in the post that introduced target failover: keeping flows on their target "helps compute intensive firewalls that may be busy processing traffic and are unable to respond to health checks" in time.

The cost was on genuine failures: existing flows kept going to the failed target and their packets were dropped, and because the load balancer is a transparent bump in the wire it doesn't tell the source, so the connection hung until the application noticed and reset it, or the flow timed out ([Mankad and Kulkarni, 2022](https://aws.amazon.com/blogs/networking-and-content-delivery/introducing-aws-gateway-load-balancer-target-failover-for-existing-flows/)). Rebalancing exists for that case.

**Cross-zone load balancing.** Off by default for a gateway load balancer (AWS, *Gateway Load Balancers*): each load balancer node then uses only the targets in its own zone. This lab's load balancer has one node, in zone a, and `fw2` is in zone b, so `gwlb.tf` turns it on.

<details class="deeper"><summary>Going deeper: where the lab's model differs from AWS</summary>

- moto stores the load balancer, target group, listener, endpoint service and endpoint, and moves no packets. cloudsync builds the data path on `gwlb`: one Geneve device per appliance, an nftables rule that hashes each new flow's 5-tuple to one appliance and marks the connection, so its replies follow, and the way back out of the endpoint it came from. The provider's private link between the endpoint and the load balancer is one node here.
- On each appliance, the appliance's own start script builds its end of the tunnel, `gnv0`, and the route that hands every packet back, as a vendor's gateway load balancer support would. The lab's Geneve carries an Ethernet frame around the packet, Linux's default (`innerprotoinherit` would carry the IP packet alone), with VNI 1 and inner link addresses of this lab's choosing. It adds no TLVs, so there are none to read.
- AWS's gateway load balancer interface takes packets up to 8,500 bytes, Geneve adds 68, so the appliance's Maximum Transmission Unit (MTU) must be at least 8,568; it doesn't fragment and sends no "fragmentation needed" message (AWS, *Gateway Load Balancers*). The lab sets 9001 on the appliances' and load balancer's links, a value of its own.

</details>

## Part 1 — The load balancer and its endpoint, in OpenTofu

**Why.** One appliance behind a route is one point of failure, and a second appliance behind a second route would split each flow's directions. A gateway load balancer gives the route tables a single target, the endpoint, and spreads flows behind it.

**What ingress routing left unsolved.** The launch post names the problem that remained after the last lab's ingress routing: one appliance behind a route is easy to add, but to make it scale and survive failures, customers had to over-provision appliances for peak load, scale them up and down by hand, or add other tools, "all of which increases operational overhead and costs" (Yun, 2020). The gateway load balancer puts a transparent gateway, one entry and exit point, together with a load balancer that spreads flows over the appliances behind it.

**How.** Seven resources in the inspection VPC and one in `vpc-web`: the subnet `gwlb-a`; the load balancer (`load_balancer_type = "gateway"`); a target group with protocol `GENEVE` on port 6081 and `target_type = "ip"`, and two attachments that put `fw1` and `fw2` in it by address; a listener that forwards to it; an endpoint service; and the endpoint in `inspect-a`.

Then the two routes that named `fw1`'s `vpc-web` network interface name the endpoint: `rt-edge`'s `10.30.1.0/24` (traffic from the Internet to `web-a`) and `rt-web`'s `0.0.0.0/0` (`web1`'s replies). Both must change together, or a flow's two directions take different paths.

```show
title: "From tofu apply to a load balancer in the path"
text: "Simulated: what your apply asks for, and where the two route tables point after it."
simplifies: "The API calls are one step each; moto's identifiers are left out, and the provider's private link between the endpoint and the load balancer is one line."
stage:
  nodes:
    ctl: {at: [60, 60], kind: host, label: "ctl: tofu apply"}
    api: {at: [320, 60], kind: cloud, label: "moto + cloudsync"}
    igw: {at: [60, 280], kind: gateway, label: "igw rt-edge"}
    vpce: {at: [320, 280], kind: router, label: "endpoint vpce-web"}
    web1: {at: [320, 460], kind: host, label: "web1 rt-web"}
    gwlb: {at: [600, 280], kind: router, label: "gwlb-insp"}
    fw1: {at: [860, 200], kind: server, label: "fw1"}
    fw2: {at: [860, 380], kind: server, label: "fw2"}
  links: [ctl-api, igw-vpce, vpce-web1, vpce-gwlb, gwlb-fw1, gwlb-fw2]
tables:
  "routes to the endpoint":
    columns: [route table, destination, target]
    rows:
      - ["rt-edge", "10.30.1.0/24", "fw1's vpc-web interface"]
      - ["rt-web", "0.0.0.0/0", "fw1's vpc-web interface"]
simulate:
  - caption: "tofu apply creates the load balancer, its GENEVE target group with fw1 and fw2, and a listener with no port: it takes every packet."
    send: [{from: ctl, to: api, label: "CreateLoadBalancer, CreateTargetGroup", color: "#1c7ed6"}]
  - caption: "Then the endpoint service, and the endpoint in vpc-web's subnet inspect-a. cloudsync gives the endpoint its address, 10.30.8.20, on the gwlb node."
    send: [{from: ctl, to: api, label: "CreateVpcEndpoint", color: "#1c7ed6"}]
    ports: {vpce:gwlb: {text: "private link", tone: ok}}
  - caption: "Both routes that named fw1 now name the endpoint, in the same apply, so the request and the reply take the same path."
    tables: {"routes to the endpoint": {set: [["rt-edge", "10.30.1.0/24", "vpce-web"], ["rt-web", "0.0.0.0/0", "vpce-web"]]}}
  - caption: "In the end the load balancer sends each flow to fw1 or fw2 in Geneve. Each appliance's start script has built its end of the tunnel, so the page comes back, but fw1's rules from the last lab name eth2 and see none of it."
    send: [{path: [igw, vpce, gwlb, fw1], label: "Geneve 6081", color: "#1c7ed6"}, {path: [fw1, gwlb, vpce, web1], label: "request", color: "#e8590c", at: 2.2}]
```

**Predict.** After Task 1, `inet` fetches `http://198.51.100.10/`. Does it get the page, and do the counters of `fw1`'s table `inet web` from the last lab move?

**Task 1.** On `ctl`, write `/root/cloud/gwlb.tf` with the subnet, the gateway load balancer `gwlb-insp`, the target group `fw-geneve` with both appliances, the listener, the endpoint service and the endpoint `vpce-web`. Change the two routes to the endpoint and apply.

```bash on:ctl
cat > /root/cloud/gwlb.tf <<'TF'
resource "aws_subnet" "gwlb_a" {
  vpc_id            = aws_vpc.insp.id
  cidr_block        = "10.50.5.0/24"
  availability_zone = "us-east-1a"
  tags              = { Name = "gwlb-a" }
}

resource "aws_lb" "gwlb" {
  name                             = "gwlb-insp"
  load_balancer_type               = "gateway"
  subnets                          = [aws_subnet.gwlb_a.id]
  enable_cross_zone_load_balancing = true
  tags                             = { Name = "gwlb-insp" }
}

resource "aws_lb_target_group" "fw" {
  name        = "fw-geneve"
  port        = 6081
  protocol    = "GENEVE"
  vpc_id      = aws_vpc.insp.id
  target_type = "ip"
  health_check {
    protocol            = "TCP"
    port                = "80"
    interval            = 10
    healthy_threshold   = 2
    unhealthy_threshold = 2
  }
}

resource "aws_lb_target_group_attachment" "fw1" {
  target_group_arn = aws_lb_target_group.fw.arn
  target_id        = "10.50.1.10"
}

resource "aws_lb_target_group_attachment" "fw2" {
  target_group_arn = aws_lb_target_group.fw.arn
  target_id        = "10.50.2.10"
}

resource "aws_lb_listener" "gwlb" {
  load_balancer_arn = aws_lb.gwlb.arn
  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.fw.arn
  }
}

resource "aws_vpc_endpoint_service" "gwlb" {
  acceptance_required        = false
  gateway_load_balancer_arns = [aws_lb.gwlb.arn]
  tags                       = { Name = "gwlb-insp" }
}

resource "aws_vpc_endpoint" "web" {
  vpc_id            = aws_vpc.web.id
  service_name      = aws_vpc_endpoint_service.gwlb.service_name
  vpc_endpoint_type = "GatewayLoadBalancer"
  subnet_ids        = [aws_subnet.inspect_a.id]
  tags              = { Name = "vpce-web" }
}
TF
sed -i -E 's/network_interface_id *= *aws_network_interface\.fw1_web\.id/vpc_endpoint_id = aws_vpc_endpoint.web.id/' /root/cloud/*.tf
grep -n vpc_endpoint_id /root/cloud/*.tf
cd /root/cloud && tofu apply
```

- `enable_cross_zone_load_balancing = true`: without it the zone a node would never pick `fw2` in zone b.
- `health_check`: TCP to port 80, where both appliances answer. Every 10 seconds, healthy after 2 successes, unhealthy after 2 failures: this lab's values, shorter than AWS's default of 5 successes so Part 3 is quick.
- The `sed` line changes the target of every route that named `fw1`'s `vpc-web` interface; `grep` shows the two lines it changed. Type `yes` at OpenTofu's plan: eight resources to add, two route tables to change.

Read the result and what cloudsync built:

```bash on:ctl
cloud-show routes | grep -A4 -E "^rt-(edge|web)"
```

```bash on:gwlb
tail -n 15 /var/log/cloudsync.log
```

From one of the lab's test runs (rt-inspect's lines trimmed; your IDs differ):

```text
rt-web (rtb-30ac7612094002379, vpc-web): subnet web-a
  10.30.0.0/16       -> local  active
  10.40.0.0/16       -> tgw-e4e5884bb9c2f6950  active
  0.0.0.0/0          -> vpce-cc13f5dafeacbc8f8  active
rt-edge (rtb-6175b8a13e1d3f402, vpc-web): gateway igw-eeb7db69e1576e348 (edge association)
  10.30.0.0/16       -> local  active
  10.30.1.0/24       -> vpce-cc13f5dafeacbc8f8  active
```

```text
2026-12-25 23:54:56 apply geneve gnv1 10.50.1.10  (gwlb-insp -> appliance 10.50.1.10 (fw1) over Geneve (UDP 6081))
2026-12-25 23:54:56 apply geneve gnv2 10.50.2.10  (gwlb-insp -> appliance 10.50.2.10 (fw2) over Geneve (UDP 6081))
2026-12-25 23:54:56 apply nft table ip gwlb  (gwlb-insp: flow stickiness (5-tuple via the connection), 2 appliances, 0 endpoints)
2026-12-25 23:54:56 apply gwlb health gwlb-insp  (gwlb-insp: health checks TCP 80 every 10 s (2 up / 2 down))
2026-12-25 23:55:02 apply address 10.30.8.20/24  (eni-vpce-cc13f5dafeacbc8f8 primary private address)
2026-12-25 23:55:02 apply gwlb back eth2  (gwlb-insp: what the appliance hands back leaves by endpoint vpce-cc13f5dafeacbc8f8)
2026-12-25 23:55:02 apply nft table ip gwlb  (gwlb-insp: flow stickiness (5-tuple via the connection), 2 appliances, 1 endpoints)
```

That's seven of the log's fifteen lines (the base setup and the `undo` lines trimmed). Both route tables now name the endpoint,
`vpce-…`. cloudsync built one Geneve device per appliance, `gnv1` to `10.50.1.10` and `gnv2` to `10.50.2.10`,
health checks on TCP 80, and an nftables table `gwlb` that picks one appliance per new flow.

### What happened

The answer to the Predict: every fetch works, through `fw1` or `fw2`, and the rules you gave `fw1` in the last lab see none of it. The internet gateway sends the request to the endpoint, the load balancer wraps it in Geneve and sends it to one appliance, and each appliance's start script has already built its end of the tunnel, `gnv0`, so the packet comes out, crosses the appliance and goes back.

`fw1`'s table `inet web` matches only packets arriving on `eth2`, its interface in `vpc-web`, which is no longer anyone's route target. Run `nft list table inet web` on `fw1`: its counters don't move, and `fw2` has no such table at all. The path is in place; the policy isn't.

```quiz
question: "Why does Task 1 change rt-web's default route as well as rt-edge's route for web-a?"
choices:
  - text: "So web1's replies go back through the endpoint and reach the appliance that saw the request"
    correct: true
    why: "A stateful appliance needs both directions; leaving the reply on fw1's interface or the internet gateway would split the flow."
  - text: "Because a gateway route table can't name an endpoint"
    why: "It can: a gateway route table's routes may target a gateway load balancer endpoint."
  - text: "To let web1 reach the load balancer's health checks"
    why: "Health checks go from the load balancer to the appliances, inside the inspection VPC."
```

## Part 2 — The appliances' policy, on Geneve traffic

**Why.** Behind a gateway load balancer, any appliance may carry any flow, and every flow arrives in the tunnel, not on the interface the old rules named. A rule that exists on one appliance, or names the wrong interface, is a rule that applies to some flows and not others. The policy must be on both appliances and match the traffic where it now arrives.

**How.** On each appliance the Geneve plumbing is already there: `gnv0` to the load balancer, `10.50.5.10`, and a hairpin route that sends whatever comes out of `gnv0` back into it. Read it:

```bash on:fw2
ip -d link show gnv0
ip rule show pref 61
ip route show table 61
```

`geneve id 1 remote 10.50.5.10 … dstport 6081` is the tunnel; rule 61 (`iif gnv0 lookup 61`) and table 61's default route through `gnv0` are the hairpin. A gateway load balancer appliance gets this from its vendor's software; in this lab the appliance's start script stands in for it.

What the appliance decides is yours: the original packet, with the client's own address, passes the appliance's forward hook on its way from `gnv0` back into `gnv0`, so a rule there with `iifname "gnv0"` sees every flow this appliance carries. The stateful table `inet fw` already does: it records each flow and drops what has no connection.

```show
title: "One request through fw2 and back"
text: "Simulated: a new flow from inet to web1 that the load balancer's hash gives to fw2, then an SSH attempt the hash gives to fw2 too."
simplifies: "The VPC routers between the endpoint, the load balancer and the appliances are left out; the outer headers are shown only on the Geneve legs."
stage:
  nodes:
    inet: {at: [60, 60], kind: cloud, label: "inet 203.0.113.10"}
    vpce: {at: [320, 60], kind: router, label: "endpoint 10.30.8.20"}
    web1: {at: [320, 300], kind: host, label: "web1 10.30.1.10"}
    gwlb: {at: [580, 60], kind: router, label: "gwlb 10.50.5.10"}
    fw1: {at: [840, 20], kind: server, label: "fw1"}
    fw2: {at: [840, 200], kind: server, label: "fw2"}
  links: [inet-vpce, vpce-web1, vpce-gwlb, gwlb-fw1, gwlb-fw2]
tables:
  "fw2's connection table":
    columns: [original direction, reply seen]
    rows: []
simulate:
  - caption: "The SYN for 10.30.1.10 port 80 reaches the endpoint through rt-edge. The load balancer hashes the 5-tuple, picks fw2, and wraps it: outer header 10.50.5.10 > 10.50.2.10, UDP 6081."
    send: [{path: [inet, vpce, gwlb], label: "SYN 203.0.113.10 > 10.30.1.10", color: "#e8590c"}, {from: gwlb, to: fw2, label: "Geneve 6081", color: "#1c7ed6", at: 1.4}]
  - caption: "fw2's gnv0 takes the SYN out. table inet gwlb accepts port 80 from gnv0 and counts it; table inet fw records the flow. The hairpin sends it back into gnv0."
    tables: {"fw2's connection table": {set: [["203.0.113.10:p > 10.30.1.10:80", "no"]]}}
    send: [{from: fw2, to: gwlb, label: "Geneve, SYN", color: "#1c7ed6"}]
  - caption: "The load balancer sends it out of the endpoint, and web1 answers. rt-web sends the SYN-ACK to the endpoint, and the connection's mark sends it to fw2 again; fw2 matches it to the flow."
    tables: {"fw2's connection table": {set: [["203.0.113.10:p > 10.30.1.10:80", "yes, ASSURED"]]}}
    send: [{path: [gwlb, vpce, web1], label: "SYN", color: "#e8590c"}, {path: [web1, vpce, gwlb, fw2], label: "SYN-ACK", color: "#c2255c", at: 1.4}]
  - caption: "An SSH SYN to web1 port 22 is hashed to fw2 as well. table inet gwlb drops it at the appliance. In the end both directions of the web flow crossed fw2, and the SSH attempt never reached vpc-web."
    send: [{path: [inet, vpce, gwlb, fw2], label: "SYN to :22", color: "#c92a2a", drop: "inet gwlb"}]
```

**Predict.** After Task 2, `inet` opens twelve connections to `web1` and tries SSH twelve times. How will the twelve split between `fw1`'s and `fw2`'s connection tables, and which appliance counts the SSH attempts?

**Task 2.** On `fw1` and on `fw2`, add the same table `inet gwlb`: from the tunnel, new connections to `web1` on port 80 pass and SSH to `web1` is dropped, each with a counter.

```bash on:fw1
nft -f /dev/stdin <<'NFT'
table inet gwlb
delete table inet gwlb
table inet gwlb {
  chain forward {
    type filter hook forward priority filter + 1; policy accept;
    iifname "gnv0" ip daddr 10.30.1.10 tcp dport 80 ct state new counter accept comment "the payment pages, through the gateway load balancer"
    iifname "gnv0" ip daddr 10.30.1.10 tcp dport 22 counter drop comment "no SSH to web1 through the gateway load balancer"
  }
}
NFT
```

```bash on:fw2
nft -f /dev/stdin <<'NFT'
table inet gwlb
delete table inet gwlb
table inet gwlb {
  chain forward {
    type filter hook forward priority filter + 1; policy accept;
    iifname "gnv0" ip daddr 10.30.1.10 tcp dport 80 ct state new counter accept comment "the payment pages, through the gateway load balancer"
    iifname "gnv0" ip daddr 10.30.1.10 tcp dport 22 counter drop comment "no SSH to web1 through the gateway load balancer"
  }
}
NFT
```

- `table inet gwlb` then `delete table inet gwlb`: the table is made, emptied and written again, so pasting twice gives one copy.
- `hook forward priority filter + 1`: it runs just after `table inet fw`, whose stateful rules still drop what has no connection. An `accept` here ends only this table's chain; a `drop` in either table drops the packet.
- `iifname "gnv0"`: what arrives from the load balancer. Replies from `web1` also arrive on `gnv0`, but with source port 80, so neither rule matches them and the chain's policy passes them.

Now the twelve connections and twelve SSH attempts, then each appliance's tables:

```bash on:inet
for i in $(seq 12); do curl -s -m 3 http://198.51.100.10/; done
for i in $(seq 12); do timeout 1 bash -c '</dev/tcp/198.51.100.10/22' 2>/dev/null || echo "SSH: no answer"; done
```

```bash on:fw1
conntrack -L -p tcp --orig-dst 10.30.1.10 --dport 80 2>/dev/null
nft list table inet gwlb
```

```text
tcp      6 85 TIME_WAIT src=203.0.113.10 dst=10.30.1.10 sport=49920 dport=80 src=10.30.1.10 dst=203.0.113.10 sport=80 dport=49920 [ASSURED] mark=0 use=1
tcp      6 85 TIME_WAIT src=203.0.113.10 dst=10.30.1.10 sport=49906 dport=80 src=10.30.1.10 dst=203.0.113.10 sport=80 dport=49906 [ASSURED] mark=0 use=1
tcp      6 85 TIME_WAIT src=203.0.113.10 dst=10.30.1.10 sport=49898 dport=80 src=10.30.1.10 dst=203.0.113.10 sport=80 dport=49898 [ASSURED] mark=0 use=1
tcp      6 54 TIME_WAIT src=203.0.113.10 dst=10.30.1.10 sport=58490 dport=80 src=10.30.1.10 dst=203.0.113.10 sport=80 dport=58490 [ASSURED] mark=0 use=1
tcp      6 85 TIME_WAIT src=203.0.113.10 dst=10.30.1.10 sport=49912 dport=80 src=10.30.1.10 dst=203.0.113.10 sport=80 dport=49912 [ASSURED] mark=0 use=1
tcp      6 55 TIME_WAIT src=203.0.113.10 dst=10.30.1.10 sport=58518 dport=80 src=10.30.1.10 dst=203.0.113.10 sport=80 dport=58518 [ASSURED] mark=0 use=1
tcp      6 55 TIME_WAIT src=203.0.113.10 dst=10.30.1.10 sport=58572 dport=80 src=10.30.1.10 dst=203.0.113.10 sport=80 dport=58572 [ASSURED] mark=0 use=1
tcp      6 85 TIME_WAIT src=203.0.113.10 dst=10.30.1.10 sport=49872 dport=80 src=10.30.1.10 dst=203.0.113.10 sport=80 dport=49872 [ASSURED] mark=0 use=1
tcp      6 85 TIME_WAIT src=203.0.113.10 dst=10.30.1.10 sport=49860 dport=80 src=10.30.1.10 dst=203.0.113.10 sport=80 dport=49860 [ASSURED] mark=0 use=1
tcp      6 55 TIME_WAIT src=203.0.113.10 dst=10.30.1.10 sport=58536 dport=80 src=10.30.1.10 dst=203.0.113.10 sport=80 dport=58536 [ASSURED] mark=0 use=1
tcp      6 55 TIME_WAIT src=203.0.113.10 dst=10.30.1.10 sport=58558 dport=80 src=10.30.1.10 dst=203.0.113.10 sport=80 dport=58558 [ASSURED] mark=0 use=1
table inet gwlb {
	chain forward {
		type filter hook forward priority filter + 1; policy accept;
		iifname "gnv0" ip daddr 10.30.1.10 tcp dport 80 ct state new counter packets 11 bytes 660 accept comment "the payment pages, through the gateway load balancer"
		iifname "gnv0" ip daddr 10.30.1.10 tcp dport 22 counter packets 145 bytes 8700 drop comment "no SSH to web1 through the gateway load balancer"
	}
}
```

Run the same on `fw2`:

```text
tcp      6 62 TIME_WAIT src=203.0.113.10 dst=10.30.1.10 sport=49934 dport=80 src=10.30.1.10 dst=203.0.113.10 sport=80 dport=49934 [ASSURED] mark=0 use=1
tcp      6 32 TIME_WAIT src=203.0.113.10 dst=10.30.1.10 sport=58470 dport=80 src=10.30.1.10 dst=203.0.113.10 sport=80 dport=58470 [ASSURED] mark=0 use=1
tcp      6 32 TIME_WAIT src=203.0.113.10 dst=10.30.1.10 sport=58550 dport=80 src=10.30.1.10 dst=203.0.113.10 sport=80 dport=58550 [ASSURED] mark=0 use=1
tcp      6 32 TIME_WAIT src=203.0.113.10 dst=10.30.1.10 sport=58476 dport=80 src=10.30.1.10 dst=203.0.113.10 sport=80 dport=58476 [ASSURED] mark=0 use=1
tcp      6 62 TIME_WAIT src=203.0.113.10 dst=10.30.1.10 sport=49946 dport=80 src=10.30.1.10 dst=203.0.113.10 sport=80 dport=49946 [ASSURED] mark=0 use=1
tcp      6 32 TIME_WAIT src=203.0.113.10 dst=10.30.1.10 sport=58524 dport=80 src=10.30.1.10 dst=203.0.113.10 sport=80 dport=58524 [ASSURED] mark=0 use=1
tcp      6 62 TIME_WAIT src=203.0.113.10 dst=10.30.1.10 sport=49858 dport=80 src=10.30.1.10 dst=203.0.113.10 sport=80 dport=49858 [ASSURED] mark=0 use=1
tcp      6 32 TIME_WAIT src=203.0.113.10 dst=10.30.1.10 sport=58494 dport=80 src=10.30.1.10 dst=203.0.113.10 sport=80 dport=58494 [ASSURED] mark=0 use=1
tcp      6 62 TIME_WAIT src=203.0.113.10 dst=10.30.1.10 sport=49940 dport=80 src=10.30.1.10 dst=203.0.113.10 sport=80 dport=49940 [ASSURED] mark=0 use=1
tcp      6 62 TIME_WAIT src=203.0.113.10 dst=10.30.1.10 sport=49888 dport=80 src=10.30.1.10 dst=203.0.113.10 sport=80 dport=49888 [ASSURED] mark=0 use=1
tcp      6 32 TIME_WAIT src=203.0.113.10 dst=10.30.1.10 sport=58586 dport=80 src=10.30.1.10 dst=203.0.113.10 sport=80 dport=58586 [ASSURED] mark=0 use=1
tcp      6 32 TIME_WAIT src=203.0.113.10 dst=10.30.1.10 sport=58510 dport=80 src=10.30.1.10 dst=203.0.113.10 sport=80 dport=58510 [ASSURED] mark=0 use=1
tcp      6 62 TIME_WAIT src=203.0.113.10 dst=10.30.1.10 sport=37472 dport=80 src=10.30.1.10 dst=203.0.113.10 sport=80 dport=37472 [ASSURED] mark=0 use=1
table inet gwlb {
	chain forward {
		type filter hook forward priority filter + 1; policy accept;
		iifname "gnv0" ip daddr 10.30.1.10 tcp dport 80 ct state new counter packets 13 bytes 780 accept comment "the payment pages, through the gateway load balancer"
		iifname "gnv0" ip daddr 10.30.1.10 tcp dport 22 counter packets 92 bytes 5520 drop comment "no SSH to web1 through the gateway load balancer"
	}
}
```

Both from one of the lab's test runs, where the lab's own checks had sent flows of their own a minute or so
before: the entries with the most seconds left are the twelve just sent, the others are the checks', and the
counters count both. Each conntrack line is one flow: `TIME_WAIT` and the seconds left before the entry goes, then the original direction (`src=203.0.113.10 … sport=49860 dport=80`), then the reply direction it expects, and `[ASSURED]`, meaning the appliance saw traffic both ways. The `counter packets` of the two rules in `inet gwlb` count this appliance's share. Your ports and the split differ from run to run.

### What happened

Every connection came back with "hello from web1", and every SSH attempt got no answer (the shell may also print `Terminated` for each attempt `timeout` ended). The answer to the Predict: the twelve flows are split between the two tables, roughly in half but not exactly, because each new source port is a new 5-tuple hashed again; together the tables hold all twelve, and no flow is in both.

Each entry is `ASSURED` with the client's own address, `203.0.113.10`: the appliance saw the original packet both ways, which only works because the load balancer sent the reply to the appliance that holds the flow.

Each SSH attempt is a new 5-tuple too, so they were spread the same way; each drop counts on the appliance that carried the attempt. Because both appliances hold the same rule, it didn't matter which. The **Geneve on the wire to fw1** test shows the outer view on `fw1` `eth1`: UDP between `10.50.5.10` and `10.50.1.10`, port 6081.

```show
title: "Geneve leaving the load balancer, live"
text: "Run the Tests panel's \"inet opens twelve connections to web1\" while this card is live: each dot is a Geneve packet on UDP 6081 between the load balancer's interface 10.50.5.10 and one of the appliances, in both directions."
live: {link: "gwlb:eth1", filter: "udp port 6081", label: "Geneve 6081", color: "#1c7ed6", after: 2}
```

```quiz
question: "Task 2 puts the SSH rule on fw1 only. What happens to SSH attempts from the Internet?"
choices:
  - text: "Those the load balancer hashes to fw1 are dropped there; those hashed to fw2 pass the appliance"
    correct: true
    why: "Each flow crosses one appliance, chosen by its 5-tuple; a rule on one appliance covers only its share."
  - text: "All are dropped, since the appliances share their rules through the load balancer"
    why: "The load balancer carries packets; each appliance has only its own rules."
  - text: "All pass, since the load balancer bypasses rules on a single appliance"
    why: "The load balancer doesn't know the appliances' rules; fw1 still drops what reaches it."
```

## Part 3 — When an appliance fails its health check

**Why.** Spreading flows is half of what the load balancer is for; the other half is taking a failed appliance out of the path without anyone changing a route.

**How.** The load balancer checks each target on TCP port 80, every 10 seconds in this lab, and calls it unhealthy after 2 failures. New flows then go only to healthy targets. Flows already on the failed target stay there by default (`no_rebalance`) until they end; with `rebalance` the load balancer moves them to another appliance, which has no state for them (AWS, *Target groups for your Gateway Load Balancers*).

<details class="deeper"><summary>Going deeper: when target failover came</summary>

Target failover for existing flows followed in October 2022, almost two years after the load balancer itself
([Mankad and Kulkarni, 2022](https://aws.amazon.com/blogs/networking-and-content-delivery/introducing-aws-gateway-load-balancer-target-failover-for-existing-flows/)).
Until then, existing flows stayed on a failed target; Concepts tells what that cost.

</details>

```show
title: "fw2 stops answering its health check"
text: "Simulated: fw2's web server on TCP port 80 stops, and new flows from inet go to fw1 only."
simplifies: "The health check is one probe per step; the endpoint and the VPC routers are left out."
stage:
  nodes:
    inet: {at: [60, 120], kind: cloud, label: "inet"}
    gwlb: {at: [380, 120], kind: router, label: "gwlb"}
    fw1: {at: [700, 20], kind: server, label: "fw1 healthy"}
    fw2: {at: [700, 220], kind: server, label: "fw2"}
  links: [inet-gwlb, gwlb-fw1, gwlb-fw2]
tables:
  "targets":
    columns: [target, health]
    rows:
      - ["10.50.1.10", "healthy"]
      - ["10.50.2.10", "healthy"]
simulate:
  - caption: "Two health checks to fw2's port 80 fail, 10 seconds apart: nothing listens there any more."
    send: [{from: gwlb, to: fw2, label: "TCP 80?", color: "#c92a2a", drop: "no listener"}]
    tables: {"targets": {set: [["10.50.2.10", "unhealthy"]]}}
  - caption: "New flows are hashed over the healthy targets only: all of them reach fw1."
    send: [{path: [inet, gwlb, fw1], label: "new flows", color: "#e8590c"}]
  - caption: "fw2 answers again; after 2 successful checks it is healthy and gets new flows again. In the end no route changed: only the target group's view of fw2 did."
    tables: {"targets": {set: [["10.50.2.10", "healthy"]]}}
    send: [{from: gwlb, to: fw2, label: "TCP 80 ok", color: "#2b8a3e"}]
```

**Predict.** With `fw2` unhealthy, `inet` opens twelve new connections. Where do they go, and does any fail?

**Task 3.** Take `fw2` out of service by stopping the web server that answers its health check, send twelve new connections from `inet` while it is out, then start the server again and see `fw2` come back.

On `fw2`, stop the server, then watch the load balancer's health log on `gwlb` until `10.50.2.10` drops out of the healthy list (about 20 seconds):

```bash on:fw2
pkill -f 'http.server 80'
```

```bash on:gwlb
tail -n 6 /var/log/pyite-gwlb-health.log
```

Then run the twelve connections from `inet` and read both appliances' tables (`conntrack -L -p tcp --orig-dst 10.30.1.10 --dport 80`):

```bash on:inet
for i in $(seq 12); do curl -s -m 3 http://198.51.100.10/; done
```

Then start `fw2`'s web server again, the way the node starts it:

```bash on:fw2
(cd /srv && python3 -m http.server 80 >/dev/null 2>&1 &)
```

### What happened

All twelve connections worked, and the new entries are all in `fw1`'s table; `fw2`'s holds only older flows, counting down to their end. The health log shows `10.50.2.10` leave the healthy list after two failed checks.

Nobody changed a route: the endpoint is still the target, and the load balancer chose among healthy appliances. About 20 seconds after the server is back, two successful checks make `fw2` healthy again, and the log has a line with both appliances.

<details class="deeper"><summary>Going deeper: when every appliance fails its check</summary>

AWS's load balancer then "picks a target at random and forwards traffic to it for the life of the flow", and because that target is unhealthy, the traffic is dropped until it is healthy again (AWS, *Health checks for your target groups*). The lab's load balancer does the same: with no healthy appliance it still hashes each new flow to one of them, drops that flow's packets while its appliance is unhealthy, and lets them through once two successful checks make that appliance healthy again. The health log then says `healthy: none`. Flows that started while an appliance was healthy aren't affected: they stay with their appliance, as in the quiz below.

So an inspection tier whose every health check fails stops new traffic rather than letting it pass uninspected; a health check that fails for a reason that has nothing to do with inspection, such as the web server this Part stops, if it stopped on every appliance at once, takes the whole path down with it.

</details>

```quiz
question: "fw2 becomes unhealthy while a long download runs through it. With the default target failover setting, what happens to that download?"
choices:
  - text: "It stays on fw2 until it ends or times out; only new flows avoid fw2"
    correct: true
    why: "no_rebalance, the default, keeps existing flows on their target whatever its health."
  - text: "It moves to fw1, which continues it"
    why: "That would need rebalance, and fw1 has no state for the flow."
  - text: "The load balancer resets it"
    why: "The default leaves existing flows alone."
```

### Measure it: fw2 answering and silent

Open the **Runs** tab. The lever **fw2's health check server on port 80** starts or stops the same server as Task 3 and waits 40 seconds, long enough for two checks to change `fw2`'s health.

A run has `inet` open twelve connections to `web1`, one every 2 seconds, while the new-connection counters of `inet gwlb` on `fw1` and `fw2` are read every 4 seconds. Run once with the lever **Answering (on)** and pin it; set it to **Stopped (off)**, apply and run again. Compare the tiles: connections completed, and new flows at each appliance. Then press **Reset**, which starts `fw2`'s server again.

In one of the lab's test runs, with `fw2` silent all twelve connections completed through `fw1`; with it answering, `fw1` took five and `fw2` seven.

## The real cloud against what we built

| | AWS Gateway Load Balancer | Azure Gateway Load Balancer | Google Cloud internal passthrough Network Load Balancer as next hop | This lab |
|---|---|---|---|---|
| How traffic reaches it | a route to a gateway load balancer endpoint | chained to a Standard public load balancer's frontend or a virtual machine's (VM's) public address; no user-defined routes needed | a static route whose next hop is the load balancer | `rt-edge` and `rt-web` to `vpce-web` |
| To the appliances | Geneve, UDP 6081, AWS TLVs | Virtual Extensible LAN (VXLAN), with an external and an internal tunnel interface | the packet as it is, to a backend with IP forwarding on | Geneve, UDP 6081, no TLVs |
| Same appliance both ways | flow stickiness, 5-tuple by default | flow stickiness to one backend instance | symmetric hashing: the same hash both ways | a connection mark from a 5-tuple hash |
| Health | TCP (default), HTTP, HTTPS | a health probe | health checks; new connections to healthy backends | TCP 80 from `gwlb` |

## Summary

- A gateway load balancer works at layer 3: it forwards whole packets to a fleet of appliances and doesn't end the client's connection.
- Geneve carries the original packet to the appliance and back, so the appliance sees the client's own address.
- You built the load balancer, its target group, its endpoint service and its endpoint with OpenTofu, and pointed both route tables at the endpoint so that requests and replies take the same path.
- Flow stickiness keeps both directions of a flow on one appliance; each new connection has a new source port and may go to the other one.
- Any appliance may carry any flow, so the same policy must be on both, and it must match traffic where it now arrives, on the tunnel interface.
- You showed from the two connection tables that the flows were split between the appliances and that no flow was in both.
- When fw2 failed its health check, new flows went to fw1 with no route change; existing flows stay on their appliance by default.
- With every appliance unhealthy, new traffic is dropped rather than passed uninspected.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Gateway load balancer | a layer 3 load balancer that forwards all IP packets to appliances | Concepts for this lab |
| Geneve | a tunnel over UDP with an identifier, variable options and the original packet inside | Concepts for this lab |
| TLV option | extra information in the Geneve header, given as a type, a length and a value | Concepts for this lab |
| Endpoint service | the load balancer as its owner offers it to other VPCs | Concepts for this lab |
| Gateway load balancer endpoint | a VPC endpoint in a subnet of your own VPC that your route tables can name | Concepts for this lab |
| Flow stickiness | sending every packet of a flow, both ways, to the same appliance | Concepts for this lab |
| Target failover | the target group setting that decides what happens to existing flows of a failed target | Concepts for this lab |
| Cross-zone load balancing | letting a load balancer node use targets outside its own zone; off by default | Concepts for this lab |
| Hairpin route | the route that sends whatever comes out of the tunnel back into it | Part 2 |
| Health check | the load balancer's regular test of each target; new flows go only to healthy ones | Part 3 |

## Verify

```console
labctl check cloud-inspection-path-gwlb-geneve
```

Run the checks in order: the twelve connections of the third are what the last two read in the appliances' tables.

## Security lens

- **Two appliances, one policy.** Whatever `fw1` blocks, `fw2` must block too, or the hash decides which flows get inspected. Keep the rule sets identical and compare them: `nft list table inet gwlb` on both. `fw1`'s old `inet web` table now matches nothing; remove it so nobody mistakes it for the policy.
- **The health check is the off switch.** An appliance that stops answering on port 80 silently stops getting traffic; one that answers but has stopped inspecting keeps getting it. Check something that proves inspection works, and alarm when a target turns unhealthy.
- **Notice it.** `conntrack -L` on each appliance and the Geneve counters (`ip -s link show gnv0`) show which appliance carries what; a share stuck at zero is a failed or bypassed appliance.
- **Who may connect.** `acceptance_required = false` lets any endpoint the endpoint service allows connect without approval. In production, require acceptance, so the security team approves each endpoint.

## Further consideration

1. The appliances here need the client's real address to apply per-client rules, and get it because Geneve keeps the original packet. What would an appliance behind an ordinary network load balancer see instead, and what would that break in `fw1`'s rules?
2. `rebalance` moves existing flows off an unhealthy appliance. Which appliance behavior would make that useful rather than harmful, and what does `fw1`'s rule against new TCP flows without a synchronize (SYN) segment do to a moved flow?

## Reference

- [AWS, *What is a Gateway Load Balancer?*](https://docs.aws.amazon.com/elasticloadbalancing/latest/gateway/introduction.html): layer 3, all IP packets on all ports, Geneve on port 6081, flow stickiness by 5-, 3- or 2-tuple, the endpoint as a VPC endpoint, endpoint and servers in different subnets (Concepts, Parts 1–2)
- [AWS, *Gateway Load Balancers*](https://docs.aws.amazon.com/elasticloadbalancing/latest/gateway/gateway-load-balancers.html): the appliance returns the packet in Geneve, cross-zone load balancing off by default, MTU 8,500, 68 bytes of Geneve, no fragmentation (Concepts)
- [AWS, *Target groups for your Gateway Load Balancers*](https://docs.aws.amazon.com/elasticloadbalancing/latest/gateway/target-groups.html): GENEVE on 6081, instance and ip targets, TLVs in option class `0x0108`, `stickiness.type`, `target_failover` with `no_rebalance` by default (Concepts, Part 3)
- [AWS, *Health checks for your target groups*](https://docs.aws.amazon.com/elasticloadbalancing/latest/gateway/health-checks.html): TCP, HTTP, HTTPS; defaults port 80, 10 s, 5 and 2; new flows to healthy targets, existing flows stay; with every target unhealthy, one picked at random per flow and its traffic dropped until it is healthy (Concepts, Part 3)
- [AWS, *Gateway route tables*](https://docs.aws.amazon.com/vpc/latest/userguide/gateway-route-tables.html): a gateway load balancer endpoint as a gateway route table target (Part 1)
- [Terraform AWS provider, *aws_lb_target_group*](https://github.com/hashicorp/terraform-provider-aws/blob/main/website/docs/r/lb_target_group.html.markdown), [*aws_vpc_endpoint*](https://github.com/hashicorp/terraform-provider-aws/blob/main/website/docs/r/vpc_endpoint.html.markdown), [*aws_vpc_endpoint_service*](https://github.com/hashicorp/terraform-provider-aws/blob/main/website/docs/r/vpc_endpoint_service.html.markdown), [*aws_route_table*](https://github.com/hashicorp/terraform-provider-aws/blob/main/website/docs/r/route_table.html.markdown): `GENEVE`, `health_check`, `GatewayLoadBalancer`, `acceptance_required`, `gateway_load_balancer_arns`, a route's `vpc_endpoint_id` (Part 1)
- [Microsoft Learn, *Gateway load balancer*](https://learn.microsoft.com/en-us/azure/load-balancer/gateway-overview): chaining, VXLAN, internal and external tunnel interfaces, flow stickiness (comparison)
- [Google Cloud, *Internal passthrough Network Load Balancers as next hops*](https://docs.cloud.google.com/load-balancing/docs/internal/ilb-next-hop-overview): symmetric hashing, health checks, IP forwarding on backends (comparison)
- [RFC 8926, *Geneve: Generic Network Virtualization Encapsulation*](https://www.rfc-editor.org/rfc/rfc8926.html): the encapsulation; Option Class and the critical bit (Section 3.5), no inherent security mechanisms (Section 6) (Introduction, Concepts)
- [Linux manual pages, *ip-link(8)*](https://man7.org/linux/man-pages/man8/ip-link.8.html): `type geneve id … remote … dstport`, default port 6081, `innerprotoinherit` (Concepts, Part 2)
- Channy Yun, [*Introducing AWS Gateway Load Balancer – Easy Deployment, Scalability, and High Availability for Partner Appliances*](https://aws.amazon.com/blogs/aws/introducing-aws-gateway-load-balancer-easy-deployment-scalability-and-high-availability-for-partner-appliances/), AWS News Blog, November 10, 2020: the problem before it, symmetric flows where ECMP can't promise them (Introduction, Concepts, Part 1)
- Milind Kulkarni, [*Integrate your custom logic or appliance with AWS Gateway Load Balancer*](https://aws.amazon.com/blogs/networking-and-content-delivery/integrate-your-custom-logic-or-appliance-with-aws-gateway-load-balancer/), AWS Networking & Content Delivery Blog, November 16, 2020: why Geneve (TLV metadata; VXLAN and GRE rejected for fixed-size fields), packet-in/packet-out, 5-tuple hash (Concepts)
- Pratik R. Mankad and Milind Kulkarni, [*Introducing AWS Gateway Load Balancer Target Failover for Existing Flows*](https://aws.amazon.com/blogs/networking-and-content-delivery/introducing-aws-gateway-load-balancer-target-failover-for-existing-flows/), AWS Networking & Content Delivery Blog, October 10, 2022: why existing flows stay by default, and what that cost (Concepts, Part 3)
