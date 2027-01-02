# Ingress routing: a firewall in front of web1 with a gateway route table

## Introduction

**What ingress routing is.** Traffic from the Internet enters a virtual private cloud (VPC) through its
internet gateway and normally goes straight to the subnet it is addressed to. Ingress routing gives the
gateway a route table of its own, so that traffic can be sent to a firewall appliance first. Amazon Web
Services (AWS) calls it a gateway route table (AWS, *Gateway route tables*).

**The problem it solves: why the gateway got a route table.** Before it, the only way to scan all incoming traffic with your own firewall was to send the traffic back to an on-premises appliance and return it to the cloud ([Stormacq, 2019](https://aws.amazon.com/blogs/aws/new-vpc-ingress-routing-simplifying-integration-of-third-party-appliances/)). The new primitive was small: a route table on the internet gateway or virtual private gateway, with an appliance's network interface as a target. Today's guide states its purpose as "fine-grain control over the routing path of traffic entering your VPC" (AWS, *Gateway route tables*).

**Where it came from.** AWS announced ingress routing in December 2019 (Stormacq, 2019). The Introduction of
`platform-cloud-vpc-middlebox`, in `cloud-foundations`, tells that story with the gateway load balancer that followed a year later.

**Where it's used today.** Azure chains a Gateway Load Balancer to the public frontend for the same job, and
Google Cloud uses its Cloud Next Generation Firewall (NGFW) rules or appliances behind an internal load
balancer ("AWS, Azure and Google Cloud compared", below).

**Where this lab fits.** The third of six labs in the series `cloud-inspection-path`, in the module
*Inspection and visibility*. The first two, `cloud-inspection-path-flow-logs` and
`cloud-inspection-path-traffic-mirroring`, only watched web1's traffic; here a firewall, `fw1`, decides what
reaches it. The next lab, `cloud-inspection-path-gwlb-geneve`, puts two appliances behind a gateway load
balancer.

## Before you start

- `cloud-inspection-path-traffic-mirroring`: finish it first. This lab starts where it ended, with web1's traffic mirrored to the sensor.
- `cloud-inspection-primer`, Parts 1, 2 and 5: why a cloud firewall is a route target, and why both directions of a flow must cross the same one.
- `firewall-inspection-asymmetry`: what a stateful firewall's connection table says when they don't.
- Subnet route tables, the local route and longest-prefix matching, from the cloud foundations module.
- nftables: a table, a chain on the forward hook, and rules with counters.

## Scenario

The sensor watches web1's traffic; nothing stops any of it. Fenwick Pay's security team wants its firewall appliance, `fw1`, to decide what the Internet may send the payment site, before web1 gets it.

`fw1` already lives in the inspection VPC, `vpc-insp`; in this lab you give it a second network interface in `vpc-web`, send the Internet's traffic for web1's subnet to it with a route table on the internet gateway, and make web1's answers come back the same way. Then you write the appliance's policy.

| Node | Role here | Addresses |
|---|---|---|
| `ctl` | you: OpenTofu in `/root/cloud`, `cloud-show` | `10.250.0.10` |
| `inet` | a user on the Internet | `203.0.113.10` |
| `igw` | vpc-web's internet gateway `igw-web`; maps web1's elastic Internet Protocol (IP) address one-to-one | `198.51.100.10` ↔ `10.30.1.10` |
| `wrouter` | vpc-web's VPC router | `eth3` faces subnet `inspect-a`, `eth4` the internet gateway |
| `fw1` | the appliance; `eth1` in vpc-insp (`10.50.1.10`), `eth2` in vpc-web subnet `inspect-a` | `eth2` `10.30.8.10`, no network interface in the cloud's application programming interface (API) yet |
| `web1` | the payment pages, subnet `web-a`, route table `rt-web` | `10.30.1.10` |

## Concepts for this lab

**A gateway route table.** A route table associated with an internet gateway, instead of a subnet, is a *gateway route table*: AWS looks it up for the traffic entering the VPC through that gateway. Its routes may target only `local`, a Gateway Load Balancer endpoint or "a network interface for a middlebox appliance", and their destination must be the whole range of the VPC or of one subnet (AWS, *Gateway route tables*). The association is called an *edge association*.

In OpenTofu it is an ordinary `aws_route_table_association` with `gateway_id` where a subnet's has `subnet_id` (Terraform AWS provider, *aws_route_table_association*).

**Where the appliance goes.** AWS's appliance considerations: the appliance sits "in a separate subnet to the source or destination traffic", and source/destination checking must be off on its interface (AWS, *Example routing options*, "Appliance considerations"). Its own subnet's route table then sends traffic on: to the internet gateway for the Internet, by the local route for the VPC.

**Why a subnet of its own.** AWS's appliance considerations require it without giving a reason, but how the VPC router applies routes fits. "Route table rules apply to all traffic that leaves a subnet", meaning traffic sent to the subnet's gateway router; traffic for another network interface in the same subnet goes over the data link layer, layer 2, "so the rules do not apply to this traffic" (AWS, *Gateway route tables*).

AWS's appliance considerations say the same from the other side: "You cannot route traffic between hosts in the same subnet through an appliance" (AWS, *Example routing options*).

An appliance in web1's own subnet would see web1's neighbors talk past it; in a subnet of its own, every packet to or from web-a has to cross a router that reads a table.

**Both ways, or not at all.** "When you route traffic through a middlebox appliance, the return traffic from the destination subnet must be routed through the same appliance. Asymmetric routing is not supported" (AWS, *Gateway route tables*). The gateway route table steers the way in; the destination subnet's own table must steer the way out.

**One node, two VPCs.** `fw1` has a port in each of two VPCs here, so that one appliance serves this lab (vpc-web) and `cloud-inspection-path-inspection-hub` (vpc-insp). The lab's map ties each of `fw1`'s interfaces in the API to one of its ports, by the subnet's VPC. `fw1`'s own settings, which no cloud API holds, already send whatever arrives on `eth2` back out of `eth2` (`ip rule ... iif eth2 lookup 102`).

## Part 1 — The appliance's interface in vpc-web

**Why.** A route can only name what exists in the VPC. Before the internet gateway can hand traffic to `fw1`, `fw1` needs a network interface in vpc-web, in a subnet of its own with a route table of its own.

```show
title: "A subnet, a route table and an interface for fw1"
text: "Simulated: what Task 1 creates, one object at a time."
simplifies: "The VPC router stands for the provider's router in every subnet; fw1's interface in vpc-insp is left out."
stage:
  nodes:
    igw: {at: [100, 60], kind: gateway, label: "internet gateway"}
    vr: {at: [460, 160], kind: router, label: "wrouter"}
    fw: {at: [820, 60], kind: server, label: "fw1 eth2"}
    web: {at: [820, 280], kind: host, label: "web1 10.30.1.10"}
  links: [igw-vr, vr-fw, vr-web]
tables:
  "vpc-web":
    columns: [object, setting]
    rows: []
simulate:
  - caption: "Subnet inspect-a, 10.30.8.0/24 in zone us-east-1a: separate from web-a, as AWS asks of an appliance."
    tables: {"vpc-web": {set: [["subnet inspect-a", "10.30.8.0/24"]]}}
  - caption: "Route table rt-inspect for it: the local route for the VPC, and 0.0.0.0/0 to the internet gateway for what fw1 sends to the Internet."
    tables: {"vpc-web": {set: [["rt-inspect", "0.0.0.0/0 -> igw"]]}}
  - caption: "fw1's interface fw1-web, 10.30.8.10, with source/destination checking off: the router will deliver it packets for web1 and accept packets from inet's address."
    tables: {"vpc-web": {set: [["fw1-web", "10.30.8.10, check off"]]}}
    ports: {vr:fw: {text: "10.30.8.1", tone: ok}}
  - caption: "Nothing sends traffic to fw1 yet. In the end inet still reaches web1 straight from the internet gateway."
    send: [{path: [igw, vr, web], label: "inet → web1", color: "#e8590c"}]
```

**Predict.** After Task 1, does inet's request to web1 cross `fw1`?

**Task 1.** On `ctl`, write `/root/cloud/ingress.tf` with subnet `inspect-a` (`10.30.8.0/24`, us-east-1a), route table `rt-inspect` (default route to the internet gateway) associated with it, a security group `appliance-web` that allows all traffic, and `fw1`'s interface `fw1-web` (`10.30.8.10`, source/destination check off, tag `pyite:node = fw1`). Apply it.

```bash on:ctl
cat > /root/cloud/ingress.tf <<'TF'
resource "aws_subnet" "inspect_a" {
  vpc_id            = aws_vpc.web.id
  cidr_block        = "10.30.8.0/24"
  availability_zone = "us-east-1a"
  tags              = { Name = "inspect-a" }
}

resource "aws_route_table" "inspect" {
  vpc_id = aws_vpc.web.id
  tags   = { Name = "rt-inspect" }
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.web.id
  }
}

resource "aws_route_table_association" "inspect_a" {
  subnet_id      = aws_subnet.inspect_a.id
  route_table_id = aws_route_table.inspect.id
}

resource "aws_security_group" "appliance_web" {
  name   = "appliance-web"
  vpc_id = aws_vpc.web.id
  ingress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_network_interface" "fw1_web" {
  subnet_id         = aws_subnet.inspect_a.id
  private_ips       = ["10.30.8.10"]
  security_groups   = [aws_security_group.appliance_web.id]
  source_dest_check = false
  tags              = { Name = "fw1-web", "pyite:node" = "fw1" }
}
TF
cd /root/cloud && tofu apply
cloud-show eni
```

```text
eni-84597e889d5630a0f sensor     vpc-web tools-a us-east-1a 10.30.9.10 source/destination check on
eni-1ff21a88f33c577e6 fw1        vpc-insp fw-a us-east-1a 10.50.1.10 source/destination check off
eni-13f3ac8963a3ced1b fw2        vpc-insp fw-b us-east-1b 10.50.2.10 source/destination check off
eni-a50c5297a467ac6d9 web1       vpc-web web-a us-east-1a 10.30.1.10 source/destination check on
eni-34d3f60ad4c0ae4f2 app1       vpc-app app-b us-east-1b 10.40.2.10 source/destination check on
eni-9fcfbe9e55092cd6f fw1-web    vpc-web inspect-a us-east-1a 10.30.8.10 source/destination check off
```

From one of the lab's test runs; your interface ids differ. `fw1` and `fw1-web` are the two with the
check off.

### What happened

`fw1` now has two interfaces in the API, one per VPC, and `cloudsync`, the lab's program that turns the cloud's objects into Linux settings, made `wrouter` the router of `inspect-a` on `eth3`. The security group lets everything through because the appliance's own rules (Part 4) are the policy; two layers that must agree are two places to get wrong.

The answer to the Predict: no. No route names `fw1-web` yet, so inet's packets still go from the internet gateway straight to web-a by the VPC's local route.

```quiz
question: "Why does AWS want the appliance in a subnet of its own, rather than in web-a next to web1?"
choices:
  - text: "Route tables apply to traffic leaving a subnet through its router; inside one subnet, packets go host to host and no route can send them to the appliance"
    correct: true
    why: "AWS: traffic to another interface's MAC address in the same subnet uses layer 2, so route table rules don't apply to it, and you can't route traffic between hosts in the same subnet through an appliance."
  - text: "Security groups don't work between two interfaces in one subnet"
    why: "They do; the problem is routing, not filtering."
  - text: "A subnet can hold only one interface with source/destination checking off"
    why: "There is no such rule; the reason is that routes don't apply inside a subnet."
```

## Part 2 — A route table on the internet gateway

**Why.** Traffic from the Internet enters the VPC at the internet gateway and goes to its destination by the local route, never touching a subnet's route table on the way in. The only place to steer it is the gateway itself.

**How.** Route table `rt-edge` holds the VPC's local route and one more specific route: `10.30.1.0/24`, web-a's whole range, to `fw1-web`. Associated with `igw-web`, it is looked up for every packet arriving from the Internet. The longer prefix wins over the local route, so packets for web1 go to `fw1`; packets for the VPC's other subnets keep the local route.

AWS also refuses a gateway route table with routes outside the VPC's ranges, with targets other than `local`, an endpoint or a network interface, or with route propagation on (AWS, *Gateway route tables*).

```show
title: "In through fw1, out around it"
text: "Simulated: inet opens a connection to web1 after Task 2, with rt-web's default route still on the internet gateway."
simplifies: "The VPC router and the internet gateway's address translation are one hop each; the closing packets are left out."
stage:
  nodes:
    inet: {at: [60, 160], kind: host, label: "inet"}
    igw: {at: [260, 160], kind: gateway, label: "igw"}
    vr: {at: [520, 160], kind: router, label: "wrouter"}
    fw: {at: [520, 20], kind: server, label: "fw1"}
    web: {at: [820, 160], kind: host, label: "web1"}
  links: [inet-igw, igw-vr, vr-fw, vr-web]
tables:
  "fw1: connection table":
    columns: [flow, state]
    rows: []
simulate:
  - caption: "inet's SYN arrives from the internet gateway. rt-edge sends 10.30.1.0/24 to fw1-web, and fw1 sees a new connection that starts with a SYN: it records it and passes it on to web1."
    send: [{path: [inet, igw, vr, fw], label: "SYN", color: "#e8590c"}, {path: [fw, vr, web], label: "SYN", color: "#e8590c", at: 2.2}]
    tables: {"fw1: connection table": {set: [["inet → web1:80", "SYN_SENT"]]}}
  - caption: "web1 answers. rt-web's default route is still the internet gateway, so the SYN-ACK goes straight out. fw1 never sees it."
    send: [{path: [web, vr, igw, inet], label: "SYN-ACK", color: "#c2255c"}]
  - caption: "inet completes the handshake. Its ACK takes rt-edge to fw1, which has seen no SYN-ACK: the ACK doesn't fit the connection it knows, and its stateful rules drop it."
    send: [{path: [inet, igw, vr], label: "ACK", color: "#e8590c"}, {from: vr, to: fw, label: "ACK", color: "#c92a2a", drop: "ct state invalid", at: 2.1}]
  - caption: "In the end the request never reaches web1: the connection half-opened through fw1 and half around it."
```

**Predict.** After Task 2, what does `curl` on inet print, and in which state does `fw1`'s connection table hold the connection?

**Task 2.** On `ctl`, write `/root/cloud/edge.tf` with route table `rt-edge`, a route `10.30.1.0/24` to `fw1-web`; associate it with the internet gateway and apply.

```bash on:ctl
cat > /root/cloud/edge.tf <<'TF'

resource "aws_route_table" "edge" {
  vpc_id = aws_vpc.web.id
  tags   = { Name = "rt-edge" }
  route {
    cidr_block           = "10.30.1.0/24"
    network_interface_id = aws_network_interface.fw1_web.id
  }
}

resource "aws_route_table_association" "edge" {
  gateway_id     = aws_internet_gateway.web.id
  route_table_id = aws_route_table.edge.id
}
TF
cd /root/cloud && tofu apply
cloud-show routes
```

```text
rtb-f49d343f1a54b330f (rtb-f49d343f1a54b330f, vpc-3b32160425d628062): main
  172.31.0.0/16      -> local  active
rtb-816947bd28bba625d (rtb-816947bd28bba625d, vpc-web): main
  10.30.0.0/16       -> local  active
rtb-b991ed2f12cf85978 (rtb-b991ed2f12cf85978, vpc-insp): main
  10.50.0.0/16       -> local  active
rtb-501148dd6aeb0c43e (rtb-501148dd6aeb0c43e, vpc-app): main
  10.40.0.0/16       -> local  active
rt-app (rtb-acd3d0964fe8adc1b, vpc-app): subnet app-b
  10.40.0.0/16       -> local  active
  10.30.0.0/16       -> tgw-2273a1737bb43d254  active
rt-web (rtb-2f150bd89de5046ba, vpc-web): subnet web-a
  10.30.0.0/16       -> local  active
  0.0.0.0/0          -> igw-8d9f57234ad12f2a2  active
  10.40.0.0/16       -> tgw-2273a1737bb43d254  active
rt-inspect (rtb-ddbd856b2146719fc, vpc-web): subnet inspect-a
  10.30.0.0/16       -> local  active
  0.0.0.0/0          -> igw-8d9f57234ad12f2a2  active
rt-edge (rtb-4bd84462082370687, vpc-web): gateway igw-8d9f57234ad12f2a2 (edge association)
  10.30.0.0/16       -> local  active
  10.30.1.0/24       -> eni-9fcfbe9e55092cd6f (fw1-web)  active
```

From one of the lab's test runs; your ids differ. The new table is the last one: `rt-edge`, associated with
the internet gateway, with web-a's range on `fw1-web`. The four `main` tables at the top are each VPC's
default table (the first belongs to moto's default VPC, which the lab doesn't use).

Now try the page from inet, and read `fw1`'s connection table:

```bash on:inet
curl -s -m 4 http://198.51.100.10/ || echo "no answer on port 80"
```

```bash on:fw1
conntrack -L -d 10.30.1.10
nft list chain inet fw forward
```

### What happened

`curl` gives up: "no answer on port 80". `conntrack` shows the connection in `SYN_SENT`, marked `[UNREPLIED]` and never `[ASSURED]`: `fw1` saw inet's synchronize (SYN) packet and nothing from web1. The counters of table `inet fw`'s drop rules have gone up, by inet's acknowledgment (ACK) and its request, which fit no connection `fw1` can confirm.

That is the Predict, and the asymmetric routing AWS doesn't support: `fw1` is stateful, it judges each packet as part of a connection, and it was shown only half of this one. A firewall that let the ACK through would be no better: it would have to pass packets it can't place in any connection.

```quiz
question: "Instead of fixing the route, a teammate removes the ct state invalid rule from fw1. What is wrong with that?"
choices:
  - text: "fw1 would pass packets it can't match to any connection it saw, and it still never sees web1's answers, so it can't inspect them"
    correct: true
    why: "The fault is the path, not the rule: half a connection can't be inspected statefully."
  - text: "Nothing: the connection works and fw1 still inspects it fully"
    why: "It may work, but fw1 sees only one direction of every flow."
  - text: "The internet gateway would then drop the answers"
    why: "The internet gateway translates web1's address either way; it doesn't track fw1's state."
```

## Part 3 — The way back through the same appliance

**Why.** The way in is the gateway route table's job; the way out is the destination subnet's. Web1's answers to the Internet use `rt-web`'s default route, so that route must name `fw1-web` too.

```show
title: "Both directions through fw1"
text: "Simulated: the same connection after Task 3, with rt-web's default route on fw1-web."
simplifies: "fw1's way on, rt-inspect's default route and the local route, is folded into its links."
stage:
  nodes:
    inet: {at: [60, 160], kind: host, label: "inet"}
    igw: {at: [260, 160], kind: gateway, label: "igw"}
    vr: {at: [520, 160], kind: router, label: "wrouter"}
    fw: {at: [520, 20], kind: server, label: "fw1"}
    web: {at: [820, 160], kind: host, label: "web1"}
  links: [inet-igw, igw-vr, vr-fw, vr-web]
tables:
  "fw1: connection table":
    columns: [flow, state]
    rows: []
simulate:
  - caption: "inet's SYN: rt-edge to fw1, fw1 records it and sends it on to web1 by inspect-a's local route."
    send: [{path: [inet, igw, vr, fw], label: "SYN", color: "#e8590c"}, {path: [fw, vr, web], label: "SYN", color: "#e8590c", at: 2.2}]
    tables: {"fw1: connection table": {set: [["inet → web1:80", "SYN_SENT"]]}}
  - caption: "web1's SYN-ACK: rt-web's default route now names fw1-web, so it reaches fw1, which matches it to the SYN."
    send: [{path: [web, vr, fw], label: "SYN-ACK", color: "#c2255c"}]
    tables: {"fw1: connection table": {set: [["inet → web1:80", "SYN_RECV"]]}}
  - caption: "fw1 sends it on by rt-inspect's default route to the internet gateway, which translates 10.30.1.10 back to 198.51.100.10."
    send: [{path: [fw, vr, igw, inet], label: "SYN-ACK", color: "#c2255c"}]
  - caption: "inet's ACK and request now fit the connection fw1 knows. In the end the connection is ESTABLISHED and ASSURED: fw1 saw both directions."
    send: [{path: [inet, igw, vr, fw, vr, web], label: "GET /", color: "#e8590c"}]
    tables: {"fw1: connection table": {set: [["inet → web1:80", "ESTABLISHED [ASSURED]"]]}}
```

**Predict.** After Task 3, web1 fetches `http://10.40.2.10/` from app1. Does that cross `fw1`?

**Task 3.** On `ctl`, change `rt-web`'s default route in `web.tf` from the internet gateway to `fw1-web`, and apply.

```bash on:ctl
sed -i 's|gateway_id = aws_internet_gateway\.web\.id|network_interface_id = aws_network_interface.fw1_web.id|' /root/cloud/web.tf
grep -A3 '"0.0.0.0/0"' /root/cloud/web.tf
cd /root/cloud && tofu apply
```

`web.tf` has one `gateway_id` line, in `rt-web`'s `0.0.0.0/0` route; `rt-inspect`'s is in `ingress.tf` and must stay on the internet gateway. Fetch the page from inet again and read `fw1`'s table:

```bash on:inet
curl -s -m 4 http://198.51.100.10/
```

```bash on:fw1
conntrack -L -p tcp -d 10.30.1.10 --dport 80
```

```text
hello from web1
conntrack v1.4.8 (conntrack-tools): 1 flow entries have been shown.
tcp      6 96 TIME_WAIT src=203.0.113.10 dst=10.30.1.10 sport=49658 dport=80 src=10.30.1.10 dst=203.0.113.10 sport=80 dport=49658 [ASSURED] mark=0 use=1
```

From one of the lab's test runs; your port and the seconds left differ.

### What happened

The connection works, and `fw1`'s entry carries `[ASSURED]`: it saw packets in both directions. Its second half, `src=10.30.1.10 dst=203.0.113.10`, is the reply direction `fw1` expected and got.

The route change touched only `0.0.0.0/0`: web1's traffic to the VPC (`10.30.0.0/16`, local) and to app1 (`10.40.0.0/16`, the transit gateway) keeps its more specific routes, which answers the Predict: no. A gateway route table can't steer traffic that enters by a transit gateway anyway (AWS, *Gateway route tables*); inspecting that is `cloud-inspection-path-inspection-hub`.

```show
title: "Both directions across fw1's eth2, live"
text: "Run the Tests panel's \"inet fetches web1's page\" while this card is live: the request comes in on fw1's eth2 and goes back out of it to web1, and web1's answer does the same the other way. Every packet of the connection crosses this link twice."
live: {link: "fw1:eth2", filter: "tcp port 80", label: "HTTP", color: "#e8590c", after: 3}
```

**Measure it.** Open the **Runs** tab. The lever **rt-web's default route** makes Task 3's route change through the cloud's API on `ctl`, toward the internet gateway or toward `fw1-web`, without editing `web.tf` (so while it points at the gateway, `tofu plan` shows the difference).

A run has `inet` open twelve connections to `web1`, one every 2 seconds, while `fw1`'s counters are read every 4 seconds. Run with the lever **To the internet gateway** and pin it; set it to **To fw1-web**, apply and run again. The tiles: connections completed and failed, new flows `fw1` counted and packets it dropped.

In one of the lab's test runs, with the route on the internet gateway none of six connections completed and `fw1` dropped 76 packets; back on `fw1-web`, all six did. Press **Reset** at the end: it puts the route back on `fw1-web`.

```quiz
question: "rt-web's 0.0.0.0/0 now targets fw1-web. A teammate also points rt-inspect's 0.0.0.0/0 at fw1-web, to be safe. What happens to web1's answers?"
choices:
  - text: "They loop: fw1 sends them on, the VPC router looks up rt-inspect and sends them back to fw1, until their TTL runs out"
    correct: true
    why: "The appliance's own subnet must send traffic on to its real next hop, the internet gateway, as AWS's example route tables show."
  - text: "They leave by the internet gateway as before"
    why: "Nothing in rt-inspect would name the internet gateway any more."
  - text: "fw1 drops them as invalid"
    why: "fw1 matches them to the connection each time; the problem is the route that brings them back."
```

## Part 4 — The appliance's own policy

**Why.** Now every packet between the Internet and web1 crosses `fw1`, which so far only enforces the Transmission Control Protocol's (TCP's) rules. The security team's policy is its own: the payment pages to anyone, never Secure Shell (SSH) from the Internet. web1's security group refuses SSH too; the firewall's rule means a mistake in one layer isn't a hole, and its counters show what was tried.

**How.** A second nftables table, `inet web`, on the forward hook just after `inet fw` (priority `filter + 1`). Its rules match only what arrives on `eth2` from outside `10.0.0.0/8` for web1: new connections to port 80 are counted and accepted, anything to port 22 is counted and dropped. An `accept` ends only this table's chain, so `inet fw`'s stateful drops still apply to everything.

```show
title: "fw1 passes HTTP and stops SSH"
text: "Simulated: inet opens a connection to port 80, then tries port 22, after Task 4."
simplifies: "Each connection is drawn as its first packet; the counters count one packet each."
stage:
  nodes:
    inet: {at: [60, 160], kind: host, label: "inet"}
    vr: {at: [400, 160], kind: router, label: "igw + wrouter"}
    fw: {at: [400, 20], kind: server, label: "fw1: table inet web"}
    web: {at: [760, 160], kind: host, label: "web1"}
  links: [inet-vr, vr-fw, vr-web]
tables:
  "fw1: inet web counters":
    columns: [rule, packets]
    rows:
      - ["tcp dport 80 accept", "0"]
      - ["tcp dport 22 drop", "0"]
simulate:
  - caption: "inet's SYN to port 80 reaches fw1 by rt-edge; the rule for new connections to port 80 counts it and accepts it."
    send: [{path: [inet, vr, fw], label: "SYN :80", color: "#e8590c"}, {path: [fw, vr, web], label: "SYN :80", color: "#e8590c", at: 1.6}]
    tables: {"fw1: inet web counters": {set: [["tcp dport 80 accept", "1"]]}}
  - caption: "inet tries port 22. The SYN reaches fw1 the same way; the port 22 rule counts it and drops it. web1 never sees it."
    send: [{path: [inet, vr], label: "SYN :22", color: "#e8590c"}, {from: vr, to: fw, label: "SYN :22", color: "#c92a2a", drop: "tcp dport 22 drop", at: 0.8}]
    tables: {"fw1: inet web counters": {set: [["tcp dport 22 drop", "1"]]}}
  - caption: "In the end the counters say what the Internet tried, read on the appliance and not on web1."
```

**Predict.** Before Task 4, inet's SSH attempt already got no answer. Where was it dropped, and which counter on `fw1` will show it after Task 4?

**Task 4.** On `fw1`, add table `inet web` with a forward chain that accepts and counts new connections from the Internet to web1's port 80 and drops and counts those to its port 22.

```bash on:fw1
nft -f /dev/stdin <<'NFT'
table inet web
delete table inet web
table inet web {
  chain forward {
    type filter hook forward priority filter + 1; policy accept;
    iifname "eth2" ip saddr != 10.0.0.0/8 ip daddr 10.30.1.10 tcp dport 80 ct state new counter accept comment "the payment pages, from the Internet"
    iifname "eth2" ip saddr != 10.0.0.0/8 ip daddr 10.30.1.10 tcp dport 22 counter drop comment "no SSH to web1 from the Internet"
  }
}
NFT
```

The first two lines make the block safe to paste twice: `table inet web` creates the table if it's missing, `delete` removes it, and the block makes it again. From inet, fetch the page and try SSH, then read the counters:

```bash on:inet
curl -s -m 4 http://198.51.100.10/; nc -z -v -w 3 198.51.100.10 22
```

```bash on:fw1
nft list table inet web
```

```text
nc: 198.51.100.10 (198.51.100.10:22): Operation timed out
hello from web1
[exit 1]
```

```text
table inet web {
	chain forward {
		type filter hook forward priority filter + 1; policy accept;
		iifname "eth2" ip saddr != 10.0.0.0/8 ip daddr 10.30.1.10 tcp dport 80 ct state new counter packets 2 bytes 120 accept comment "the payment pages, from the Internet"
		iifname "eth2" ip saddr != 10.0.0.0/8 ip daddr 10.30.1.10 tcp dport 22 counter packets 5 bytes 300 drop comment "no SSH to web1 from the Internet"
	}
}
```

From one of the lab's test runs, where the lab's own checks had sent a request and SSH attempts of
their own before; your counters may be lower. (`nc` writes its error before `curl`'s page reaches the terminal,
and `[exit 1]` is `nc`'s exit code.)

### What happened

Each new Hypertext Transfer Protocol (HTTP) connection adds one packet, its SYN, to the accept rule: `ct state new` matches only a connection's first packet. Every SSH attempt was dropped at `fw1`, and `nc` retried its SYN before it gave up, so the drop rule counts several packets per attempt (60 bytes each).

For the Predict: before Task 4, `fw1` passed the SYN for port 22 and web1's security group dropped it on the VPC router, where only the flow log of `cloud-inspection-path-flow-logs` recorded it (`REJECT`). Now `fw1` drops it first and counts it in `tcp dport 22 drop`.

Two layers now refuse SSH: if someone opens port 22 in the security group by mistake, the appliance still stops it.

```quiz
question: "The security team wants fw1 to drop every new connection from the Internet to web1 except port 80, not just SSH. What do you change?"
choices:
  - text: "Replace the port 22 rule with one that drops every new connection to web1 from outside 10.0.0.0/8 after the port 80 accept"
    correct: true
    why: "Rules are evaluated in order: the accept for port 80 ends the chain for HTTP, and the broader drop catches the rest. Ping would need its own accept if it should still work."
  - text: "Set the chain's policy to drop"
    why: "That would also drop web1's answers, traffic to other subnets and everything else fw1 forwards."
  - text: "Remove ct state new from the port 80 rule"
    why: "That changes which packets of a port 80 connection are counted, not what else is allowed."
```

## AWS, Azure and Google Cloud compared

| | AWS | Azure | Google Cloud | This lab |
|---|---|---|---|---|
| Steer traffic from the Internet to an appliance | gateway route table on the internet gateway: a subnet's range to the appliance's network interface or a Gateway Load Balancer endpoint | Gateway Load Balancer chained to a public load balancer or a virtual machine's (VM's) public address | Cloud Next Generation Firewall (NGFW) rules; third-party appliances behind an internal passthrough Network Load Balancer | `rt-edge`, edge association with `igw-web` |
| Send the answers back through it | the destination subnet's route table: 0.0.0.0/0 to the same appliance | user-defined route (UDR), next hop type **Virtual appliance** | a static route whose next hop is the internal passthrough Network Load Balancer | `rt-web` 0.0.0.0/0 to `fw1-web` |
| What the appliance needs | source/destination checking off | **Enable IP forwarding** on its network interface | `can-ip-forward` on the VM | `source_dest_check = false` |
| Symmetry | "Asymmetric routing is not supported" | UDR equal-cost multipath doesn't ensure return-path symmetry | symmetric hashing on the load balancer | both route tables name `fw1-web` |

## Implementation notes

- AWS adds that the target network interface must be attached to a running instance and, for traffic through an internet gateway, have a public IP address (AWS, *Gateway route tables*). The lab's model doesn't need one, so `fw1-web` has none; on AWS, give it one.
- In the lab, `cloudsync` puts `rt-edge` on `wrouter` as rules for what arrives from the internet gateway's port, looked up before the VPC's local route.
- AWS's VPC console also has a middlebox routing wizard that writes these route tables for you (AWS, *Example routing options*).

## Summary

- A gateway route table is associated with the internet gateway instead of a subnet, and it steers traffic as it enters the VPC.
- You gave fw1 a network interface in a subnet of its own, with source/destination checking off, and a route table that sends what it forwards on to the internet gateway.
- The appliance needs its own subnet because route tables apply to traffic that leaves a subnet through its router, not to traffic between two interfaces inside it.
- With only the way in steered, fw1 saw inet's first packet and none of web1's answers, and its stateful rules dropped the rest of the connection.
- Pointing web1's default route at the same interface brought both directions through fw1, and its connection table marked the flow as assured.
- The more specific routes, to the VPC and to vpc-app, still bypass fw1: only the default route changed.
- You wrote a policy on fw1 that accepts web requests and drops SSH from the Internet, and read what was tried from its counters.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Gateway route table | a route table associated with an internet gateway instead of a subnet | Concepts for this lab |
| Edge association | the association of a route table with a gateway | Concepts for this lab |
| Source/destination checking | the check on a network interface that must be off for an appliance | Concepts for this lab |
| Local route | the route that delivers traffic inside the VPC's own range | Part 2 |
| Asymmetric routing | a flow whose two directions take different paths, so an appliance sees only half of it | Part 2 |
| Connection table | the appliance's list of the connections it has seen, with their states | Part 2 |
| Assured | the mark on a connection that fw1 has seen in both directions | Part 3 |
| Forward hook | the point where nftables judges packets that a node passes on | Part 4 |
| Counter | the packets and bytes a rule has matched | Part 4 |

## Verify

```console
labctl check cloud-inspection-path-ingress-routing
```

## Security lens

- **One appliance is one point of failure.** If `fw1` stops, web1 is unreachable from the Internet: both directions now depend on it. That is the case for `cloud-inspection-path-gwlb-geneve`, where a load balancer spreads flows over two appliances and skips one that fails its health check.
- **The bypass is a route.** Anyone who can change `rt-edge` or `rt-web` can take `fw1` out of the path, and traffic keeps flowing. Watch the route tables: `cloud-show routes` here; in AWS, alarm on route table changes in the account's API activity log.
- **Notice what is tried.** `nft list table inet web` on `fw1` counts SSH attempts from the Internet; a counter that climbs fast is scanning or password guessing aimed at the payment site. The flow log on web1's interface no longer records them, because they never reach it.
- **The appliance's own exposure.** `appliance-web` allows everything to `fw1-web`. Keep `fw1`'s own services (SSH for its administrators) off `eth2`, or limit them to the security team's addresses.

## Further consideration

1. Fenwick Pay adds a second web subnet, `web-b`, in zone us-east-1b. What do you add to `rt-edge` and to `web-b`'s route table, and what does AWS's other form, replacing the target of the gateway route table's local route, change for subnets added later?
2. `fw1` is in zone us-east-1a. What happens to web-b's inspected traffic if that zone fails, and how would one appliance per zone keep both directions of each flow on one appliance?

## Reference

- [AWS, *Gateway route tables*](https://docs.aws.amazon.com/vpc/latest/userguide/gateway-route-tables.html): purpose, allowed targets and destinations, rules for associating, no asymmetric routing, no control of transit gateway traffic, running instance and public IP address for the target, route table rules apply to traffic leaving a subnet, not to layer 2 traffic inside it (Concepts, Parts 1–3, Implementation notes)
- [AWS, *Example routing options*](https://docs.aws.amazon.com/vpc/latest/userguide/route-table-options.html), "Routing for a middlebox appliance": appliance considerations (separate subnet, source/destination checking off, no routing between hosts of one subnet), the gateway, destination-subnet and appliance-subnet route tables, the middlebox routing wizard (Concepts, Parts 1–3, Implementation notes)
- [Terraform AWS provider, *aws_route_table_association*](https://github.com/hashicorp/terraform-provider-aws/blob/main/website/docs/r/route_table_association.html.markdown): `gateway_id` in place of `subnet_id` (Concepts, Part 2)
- [Microsoft Learn, *Gateway load balancer*](https://learn.microsoft.com/en-us/azure/load-balancer/gateway-overview); [*Azure virtual network traffic routing*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-networks-udr-overview): Virtual appliance next hop, IP forwarding, ECMP without symmetry (comparison)
- [Google Cloud, *Internal passthrough Network Load Balancers as next hops*](https://docs.cloud.google.com/load-balancing/docs/internal/ilb-next-hop-overview): third-party appliances, symmetric hashing, `can-ip-forward`; [*Cloud NGFW overview*](https://docs.cloud.google.com/firewall/docs/about-firewalls) (comparison)
- [*conntrack(8)*](https://manpages.debian.org/bookworm/conntrack/conntrack.8.en.html): listing the connection table (Parts 2–3); [nftables, *nft(8)*](https://www.netfilter.org/projects/nftables/manpage.html): tables, base chain priorities, counters (Part 4)
- Sébastien Stormacq, [*New – VPC Ingress Routing – Simplifying Integration of Third-Party Appliances*](https://aws.amazon.com/blogs/aws/new-vpc-ingress-routing-simplifying-integration-of-third-party-appliances/), AWS News Blog, December 3, 2019: the launch, and what customers did before it (Concepts)
