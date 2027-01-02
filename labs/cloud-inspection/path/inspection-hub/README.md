# A central inspection VPC behind the transit gateway, and appliance mode

## Introduction

**What a central inspection VPC is.** When a company has many virtual private clouds (VPCs), it can put an
appliance in each, or it can send the traffic between them through one VPC of appliances. Amazon Web Services
(AWS) builds the second design with a transit gateway, the hub that joins the VPCs: its route tables send
each spoke's traffic to the appliance VPC first (AWS, *How AWS Transit Gateway works*).

**Why one inspection VPC, and what it costs.** AWS's multi-VPC whitepaper puts the case plainly: with the transit gateway's hub and spoke, the firewall lives in a separate security VPC, which "provides a simplified and central approach to manage inspection", and both the source and the destination addresses are preserved, so the firewall sees them.

The same section opens with a cost warning: "To reduce costs, you should be selective" about what passes them, for example by inspecting only traffic between security zones that don't trust each other ([AWS, *Building a Scalable and Secure Multi-VPC AWS Network Infrastructure*](https://docs.aws.amazon.com/whitepapers/latest/building-scalable-secure-multi-vpc-network-infrastructure/centralized-network-security-for-vpc-to-vpc-and-on-premises-to-vpc-traffic.html)). Here, everything between the web and the app VPCs is inspected.

**Where it came from.** The reading `cloud-inspection-primer` tells how AWS built these tools up between 2015
and 2020. The setting this lab turns on came late in that run: AWS's document history for transit gateways
lists appliance mode as added on October 29, 2020 ([AWS, *Document history for transit
gateways*](https://docs.aws.amazon.com/vpc/latest/tgw/doc-history.html)).

**Where it's used today.** AWS's Security Reference Architecture names a central inspection VPC reached
through a transit gateway as one of its deployment models for Network Firewall ([AWS, *Security Reference
Architecture*, Network account](https://docs.aws.amazon.com/prescriptive-guidance/latest/security-reference-architecture/network.html)).

**Where this lab fits.** The fifth of six labs in the series `cloud-inspection-path`, in the module
*Inspection and visibility*. `cloud-inspection-path-gwlb-geneve` put `fw1` and `fw2` in the Internet's path
to `web1`; here the same two appliances inspect the traffic between `web1` and `app1`. The last lab,
`cloud-inspection-path-network-firewall`, teaches them to look inside that traffic.

## Before you start

- `cloud-inspection-primer`, Part 2: why a stateful appliance must see both directions of a flow, and what appliance mode does.
- `cloud-inspection-path-gwlb-geneve`: the two appliances, their stateful rules and the counters you read here.
- The first lab of this series: a flow log, its log group and its records.
- `cloud-hybrid-dc-vpn-two-tunnels` or `platform-cloud-connect-transit`: transit gateway route tables, association and propagation.

## Scenario

Traffic from the Internet to `web1` now crosses `fw1` or `fw2` behind the gateway load balancer. Traffic between Fenwick Pay's own tiers doesn't: `web1` reaches the payments application on `app1` straight through the transit gateway, with nothing in between. The security team wants that traffic inspected too, by the same two appliances, without putting appliances in every VPC.

You attach the inspection VPC to the transit gateway in both zones and send everything between the spokes through it. The first try breaks `web1`'s connections to `app1`; you find out why from the appliances' counters, fix it with one attachment setting, **appliance mode**, and then measure the difference with the setting off and on.

| Node | Role | Addresses, zone |
|---|---|---|
| `ctl` | you: OpenTofu in `/root/cloud`, `cloud-show` | `10.250.0.10` |
| `wrouter`, `web1` | `vpc-web` (`10.30.0.0/16`), attached in zone a (`wrouter` `eth5` – `hub` `eth1`) | `web1` `10.30.1.10`, us-east-1a |
| `arouter`, `app1` | `vpc-app` (`10.40.0.0/16`), attached in zone b (`arouter` `eth2` – `hub` `eth2`) | `app1` `10.40.2.10`, us-east-1b, page "hello from app1" |
| `hub` | the transit gateway `tgw`; each route table is a Virtual Routing and Forwarding (VRF) instance | |
| `irouter` | `vpc-insp` (`10.50.0.0/16`); attachment links in zone a (`eth3` – `hub` `eth3`, subnet `tgw-a`) and zone b (`eth4` – `hub` `eth4`, subnet `tgw-b`) | |
| `fw1`, `fw2` | the appliances, stateful nftables in `table inet fw` | `fw1` `10.50.1.10` (subnet `fw-a`, us-east-1a), `fw2` `10.50.2.10` (`fw-b`, us-east-1b) |
| `inet`, `igw`, `gwlb`, `sensor` | the Internet path of the last lab; unchanged | |

## Concepts for this lab

**A central inspection VPC.** Instead of an appliance in every VPC, the spokes send each other's traffic to one VPC of appliances through the transit gateway.

AWS uses two transit gateway route tables in its own example (AWS, *How AWS Transit Gateway works*): the spokes are associated with a **spoke table** that has one static route, `0.0.0.0/0` to the appliance VPC's attachment; the appliance VPC is associated with an **appliance table** that holds the spokes' propagated ranges. Inside the appliance VPC, the attachment's subnets route `0.0.0.0/0` to the appliance, and the appliance's subnet routes back to the transit gateway.

**An attachment in two zones.** A VPC attachment takes one subnet in each Availability Zone it uses, and the transit gateway puts a network interface in each (AWS, *Amazon VPC attachments in Transit Gateway*). Here `tgw-a` and `tgw-b`, one per zone, each routing to its own zone's appliance.

**Which zone a flow takes.** Without appliance mode, the transit gateway tries to keep traffic in the zone it came from until it reaches its destination (AWS, *How AWS Transit Gateway works*). `web1` is in zone a and `app1` in zone b, so the request goes to the zone a appliance and the reply to the zone b one.

`fw2` never saw the request; to its stateful rules, the reply belongs to no connection, and it drops it.

**Appliance mode.** With **appliance mode** on the inspection VPC's attachment, the transit gateway picks one network interface there by a flow hash, keeps the flow on it for its life, and sends the return traffic to the same one.

AWS adds conditions: attach the appliance VPC to exactly one transit gateway, since transit gateways share no flow state. A Network Firewall attachment, or a gateway load balancer created through the transit gateway, gets appliance mode turned on automatically.

**Why the fix is in the transit gateway.** Each appliance keeps its own connection table, and nothing in this design copies one appliance's state to the other. The transit gateway is the one device on both directions of every flow, so it is where the fix goes: the whitepaper's design returns traffic to the transit gateway in the same zone after inspection, and says "this is possible due to the appliance mode feature" (same whitepaper).

AWS also lists what it costs. Turning appliance mode on for an attachment that already carries traffic "might affect that attachment's current route", since flows may now go to any zone, and the stickiness is "guaranteed only for source and destination traffic that originate towards the Inspection VPC" (AWS, *How AWS Transit Gateway works*): traffic that reaches the inspection VPC some other way isn't covered.

**Route order.** A transit gateway route table uses the most specific route; for the same range, a static route wins over a propagated one (AWS, *How AWS Transit Gateway works*). That is why `0.0.0.0/0` in the spoke table sends `vpc-app`'s range to the inspection VPC: the spoke table has no propagated routes at all.

<details class="deeper"><summary>Going deeper: how the lab's hub picks a zone, and where it differs</summary>

cloudsync, the program that turns the cloud's objects into Linux settings on the lab's nodes, builds the transit gateway on `hub`: one VRF per route table, one link per attachment and zone. For a route to an attachment with links in two zones, appliance mode `disable` sends a packet out of the link in the zone it entered `hub` from (the ingress attachment's zone), and `enable` picks a link per flow by a symmetric hash of its 5-tuple, the same for both directions.

On `irouter`, a packet from a zone's link is looked up in the route table of that zone's attachment subnet, and a subnet's route to the transit gateway leaves by its own zone's link. AWS's own hash and its per-zone network interfaces are not modeled beyond that: two links and a choice between them.

</details>

## Part 1 — Through the inspection VPC, appliance mode off

**Why.** Inspecting traffic between tiers means making the transit gateway send it somewhere it wouldn't go on its own. The spokes' ranges are propagated: left as they are, the transit gateway sends `web1`'s packets straight to `vpc-app`.

**How.** Three changes, in two files. `hub.tf` adds the inspection VPC's side: the attachment subnets `tgw-a` and `tgw-b` with routes to `fw1` and `fw2`, `rt-fw` for the appliances' subnets with `10.0.0.0/8` back to the transit gateway, the attachment with `appliance_mode_support` from a variable (`disable`, AWS's default, for now), and the tables `tgw-spokes` and `tgw-insp`. `transit.tf` moves `vpc-web` and `vpc-app` off `tgw-rt`: associated with `tgw-spokes`, propagating into `tgw-insp`.

```show
title: "web1 to app1 through the inspection VPC, appliance mode off"
text: "Simulated: web1 (zone a) opens a TCP connection to app1 (zone b) through tgw-spokes and the inspection VPC."
simplifies: "The VPC routers are folded into the transit gateway's links; each zone of the inspection VPC's attachment is one line to its appliance."
stage:
  nodes:
    web1: {at: [60, 140], kind: host, label: "web1 zone a"}
    hub: {at: [440, 140], kind: router, label: "transit gateway"}
    fw1: {at: [440, 0], kind: server, label: "fw1 zone a"}
    fw2: {at: [440, 300], kind: server, label: "fw2 zone b"}
    app1: {at: [820, 140], kind: host, label: "app1 zone b"}
  links: [web1-hub, hub-fw1, hub-fw2, hub-app1]
tables:
  "connection tables":
    columns: [appliance, web1 > app1:80]
    rows:
      - ["fw1", "none"]
      - ["fw2", "none"]
simulate:
  - caption: "The SYN enters the transit gateway from vpc-web, in zone a. tgw-spokes sends 0.0.0.0/0 to vpc-insp, and with appliance mode off the transit gateway keeps the zone: tgw-a, then fw1."
    send: [{path: [web1, hub, fw1], label: "SYN", color: "#e8590c"}]
    tables: {"connection tables": {set: [["fw1", "SYN seen"]]}}
  - caption: "fw1 passes it; rt-fw sends it back to the transit gateway, where tgw-insp has vpc-app's propagated range."
    send: [{path: [fw1, hub, app1], label: "SYN", color: "#e8590c"}]
  - caption: "app1's SYN-ACK enters the transit gateway from vpc-app, in zone b. Same spoke table, same default route, but zone b: tgw-b, then fw2."
    send: [{path: [app1, hub], label: "SYN-ACK", color: "#c2255c"}, {from: hub, to: fw2, label: "SYN-ACK", color: "#c92a2a", drop: "no connection", at: 0.8}]
  - caption: "fw2 has no connection for a SYN-ACK it never saw the SYN of, and drops it. In the end web1's SYN is retried, takes the same path, and the connection never opens."
    tables: {"connection tables": {set: [["fw2", "reply dropped"]]}}
```

**Predict.** After Task 1, `web1` opens ten connections to `app1`, each from a new source port. How many complete? Which appliance's "new flows inspected" counter moves, and which drop counter?

**Task 1.** On `ctl`, write `/root/cloud/hub.tf` and replace `/root/cloud/transit.tf`, then apply.

```bash on:ctl
cat > /root/cloud/hub.tf <<'TF'
variable "appliance_mode" {
  type    = string
  default = "disable"
  validation {
    condition     = contains(["disable", "enable"], var.appliance_mode)
    error_message = "appliance_mode is disable or enable."
  }
}

resource "aws_subnet" "tgw_a" {
  vpc_id            = aws_vpc.insp.id
  cidr_block        = "10.50.11.0/24"
  availability_zone = "us-east-1a"
  tags              = { Name = "tgw-a" }
}

resource "aws_subnet" "tgw_b" {
  vpc_id            = aws_vpc.insp.id
  cidr_block        = "10.50.12.0/24"
  availability_zone = "us-east-1b"
  tags              = { Name = "tgw-b" }
}

resource "aws_route_table" "tgw_a" {
  vpc_id = aws_vpc.insp.id
  tags   = { Name = "rt-tgw-a" }
  route {
    cidr_block           = "0.0.0.0/0"
    network_interface_id = aws_network_interface.fw1.id
  }
}

resource "aws_route_table" "tgw_b" {
  vpc_id = aws_vpc.insp.id
  tags   = { Name = "rt-tgw-b" }
  route {
    cidr_block           = "0.0.0.0/0"
    network_interface_id = aws_network_interface.fw2.id
  }
}

resource "aws_route_table_association" "tgw_a" {
  subnet_id      = aws_subnet.tgw_a.id
  route_table_id = aws_route_table.tgw_a.id
}

resource "aws_route_table_association" "tgw_b" {
  subnet_id      = aws_subnet.tgw_b.id
  route_table_id = aws_route_table.tgw_b.id
}

resource "aws_route_table" "fw" {
  vpc_id = aws_vpc.insp.id
  tags   = { Name = "rt-fw" }
  route {
    cidr_block         = "10.0.0.0/8"
    transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  }
  depends_on = [aws_ec2_transit_gateway_vpc_attachment.insp]
}

resource "aws_route_table_association" "fw_a" {
  subnet_id      = aws_subnet.fw_a.id
  route_table_id = aws_route_table.fw.id
}

resource "aws_route_table_association" "fw_b" {
  subnet_id      = aws_subnet.fw_b.id
  route_table_id = aws_route_table.fw.id
}

resource "aws_ec2_transit_gateway_vpc_attachment" "insp" {
  transit_gateway_id     = aws_ec2_transit_gateway.tgw.id
  vpc_id                 = aws_vpc.insp.id
  subnet_ids             = [aws_subnet.tgw_a.id, aws_subnet.tgw_b.id]
  appliance_mode_support = var.appliance_mode
  tags                   = { Name = "vpc-insp" }
}

resource "aws_ec2_transit_gateway_route_table" "spokes" {
  transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  tags               = { Name = "tgw-spokes" }
}

resource "aws_ec2_transit_gateway_route" "spokes_default" {
  destination_cidr_block         = "0.0.0.0/0"
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.insp.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.spokes.id
}

resource "aws_ec2_transit_gateway_route_table" "insp" {
  transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  tags               = { Name = "tgw-insp" }
}

resource "aws_ec2_transit_gateway_route_table_association" "insp" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.insp.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.insp.id
}
TF
cat > /root/cloud/transit.tf <<'TF'
resource "aws_ec2_transit_gateway" "tgw" {
  amazon_side_asn                 = 64512
  default_route_table_association = "disable"
  default_route_table_propagation = "disable"
  tags                            = { Name = "tgw" }
}

resource "aws_ec2_transit_gateway_vpc_attachment" "web" {
  transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  vpc_id             = aws_vpc.web.id
  subnet_ids         = [aws_subnet.web_a.id]
  tags               = { Name = "vpc-web" }
}

resource "aws_ec2_transit_gateway_vpc_attachment" "app" {
  transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  vpc_id             = aws_vpc.app.id
  subnet_ids         = [aws_subnet.app_b.id]
  tags               = { Name = "vpc-app" }
}

resource "aws_ec2_transit_gateway_route_table_association" "web" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.web.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.spokes.id
}

resource "aws_ec2_transit_gateway_route_table_propagation" "web" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.web.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.insp.id
}

resource "aws_ec2_transit_gateway_route_table_association" "app" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.app.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.spokes.id
}

resource "aws_ec2_transit_gateway_route_table_propagation" "app" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.app.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.insp.id
}
TF
cd /root/cloud && tofu apply
```

- `rt-tgw-a` and `rt-tgw-b`: whatever the transit gateway delivers into zone a goes to `fw1`, into zone b to `fw2`.
- `rt-fw`'s `10.0.0.0/8`: what the appliances pass on, back to the transit gateway; their own VPC's `10.50.0.0/16` stays local, the more specific route.
- `depends_on`: the attachment first, then the route that sends to it.
- `validation`: only `disable` and `enable` are accepted, the provider's two values for `appliance_mode_support` (Terraform AWS provider, *aws_ec2_transit_gateway_vpc_attachment*).
- In `transit.tf`, `tgw-rt` is gone; the associations and propagations now name the two new tables. OpenTofu replaces each association, since it can't move one in place.

Type `yes` at the plan. Then read the transit gateway and try the connections:

```bash on:ctl
cloud-show tgw
```

```bash on:web1
for i in $(seq 10); do curl -s -m 2 -o /dev/null -w "%{http_code}\n" http://10.40.2.10/; done
```

```bash on:fw2
nft list chain inet fw forward
```

From one of the lab's test runs, `cloud-show tgw` and then `web1`'s loop (eight of its ten `000` lines trimmed):

```text
tgw-attach-b8ffffd5ad3907906 vpc-web: zones us-east-1a; appliance mode disable; associated with tgw-spokes; propagates to tgw-insp
tgw-attach-80d389b8b645fb9b0 vpc-app: zones us-east-1b; appliance mode disable; associated with tgw-spokes; propagates to tgw-insp
tgw-attach-3ad692f7bcd83efa2 vpc-insp: zones us-east-1a, us-east-1b; appliance mode disable; associated with tgw-insp; propagates to none
tgw-spokes: static 0.0.0.0/0 -> tgw-attach-3ad692f7bcd83efa2
```

```text
000
000
```

Your attachment IDs differ. `curl` prints `000` when no web answer came back in its 2 seconds.

### What happened

The answer to the Predict: none complete. On `fw1`, "new flows inspected" grew by ten: every synchronize (SYN) segment entered the transit gateway in zone a and reached `fw1`, which passed it on to `app1`. On `fw2`, the drop rule "no connection for this packet" grew: every SYN-ACK entered in zone b and reached `fw2`, whose connection table had nothing for it.

Each appliance did its job correctly; the two together broke every connection, because they share no state. Between two hosts in the *same* zone it would have worked, which is how this hides in testing.

```show
title: "The SYNs go to zone a, live"
text: "Run the Tests panel's \"web1 opens ten connections to app1\" while this card is live: on the transit gateway's link to the inspection VPC in zone a, each SYN goes out to fw1 and comes back from it. No SYN-ACK ever crosses this link."
live: {link: "hub:eth3", filter: "tcp port 80", label: "SYN", color: "#e8590c", after: 1}
```

```show
title: "The SYN-ACKs go to zone b, live"
text: "Run the Tests panel's \"web1 opens ten connections to app1\" while this card is live: on the link to the inspection VPC in zone b, each of app1's SYN-ACKs goes out to fw2, and none comes back."
live: {link: "hub:eth4", filter: "tcp port 80", label: "SYN-ACK", color: "#c2255c", after: 1}
```

```quiz
question: "web1 (zone a) and a server in zone a of another VPC on the same transit gateway talk through this design with appliance mode off. Does it work?"
choices:
  - text: "Yes: both directions enter the transit gateway in zone a, so both reach fw1"
    correct: true
    why: "Without appliance mode the transit gateway keeps each direction in the zone it came from; within one zone that is the same appliance."
  - text: "No: the transit gateway alternates zones packet by packet"
    why: "It keeps traffic in its source zone; it doesn't alternate."
  - text: "It never reaches the transit gateway at all"
    why: "Only traffic inside one VPC stays on the VPC's local route; traffic to another VPC on the transit gateway goes through it."
```

## Part 2 — Which zone carried each direction: transit gateway flow logs

**Why.** The counters say `fw1` saw requests and `fw2` dropped replies. A flow log says it per flow, from the transit gateway's side, as you would read it on AWS where you can't log in to the transit gateway. "You can create flow logs for your transit gateways" (AWS, *Logging network traffic using Transit Gateway Flow Logs*), and each record names the attachment it was recorded for and, for a VPC attachment, the subnet and zone on either side.

**How.** One `aws_flow_log` with `transit_gateway_id` instead of a VPC, subnet or interface, into a CloudWatch Logs group. With no `log_format`, the records use the default, which "includes all version 2 to version 6 fields" in AWS's order. The fields that answer the question:

| Field (position) | What it is (AWS) |
|---|---|
| `tgw-attachment-id` (5) | "the transit gateway attachment for which traffic is being recorded" |
| `tgw-dst-vpc-id` (9), `tgw-dst-subnet-id` (11), `tgw-dst-az-id` (15) | where the packet went next: the destination attachment's VPC, subnet and zone |
| `srcaddr`, `dstaddr`, `srcport`, `dstport` (17–20) | the flow |
| `flow-direction` (34) | "the direction of the flow with respect to the transit gateway", `ingress` or `egress`; the lab writes `ingress` for a packet coming into the transit gateway from that attachment, `egress` for one leaving to it |

A transit gateway flow log takes one aggregation interval: with `transit_gateway_id`, "max_aggregation_interval must be 60 seconds" (Terraform AWS provider, *aws_flow_log*).

```show
title: "What the transit gateway records, appliance mode off"
text: "Simulated: one connection's first two packets as egress records at vpc-insp's attachment. Same attachment, two zones."
simplifies: "Only the records for vpc-insp's attachment are shown; each spoke gets its own ingress and egress records too."
stage:
  nodes:
    web1: {at: [60, 140], kind: host, label: "web1 zone a"}
    hub: {at: [440, 140], kind: router, label: "transit gateway"}
    fw1: {at: [440, 0], kind: server, label: "tgw-a, fw1"}
    fw2: {at: [440, 300], kind: server, label: "tgw-b, fw2"}
    app1: {at: [820, 140], kind: host, label: "app1 zone b"}
  links: [web1-hub, hub-fw1, hub-fw2, hub-app1]
tables:
  "flow-tgw: egress at vpc-insp":
    columns: [flow, tgw-dst-subnet, tgw-dst-az]
    rows: []
simulate:
  - caption: "The SYN leaves the transit gateway toward vpc-insp by its zone a network interface: an egress record for vpc-insp's attachment, destination subnet tgw-a."
    send: [{path: [web1, hub, fw1], label: "SYN :80", color: "#e8590c"}]
    tables: {"flow-tgw: egress at vpc-insp": {set: [["web1 > app1:80", "tgw-a", "zone a"]]}}
  - caption: "The SYN-ACK leaves toward vpc-insp by zone b's: another egress record for the same attachment, destination subnet tgw-b. One flow, two zones: the proof, without logging in to an appliance."
    send: [{path: [app1, hub, fw2], label: "SYN-ACK", color: "#c2255c"}]
    tables: {"flow-tgw: egress at vpc-insp": {set: [["app1:80 > web1", "tgw-b", "zone b"]]}}
```

**Predict.** Both egress records toward `vpc-insp` carry the same `tgw-attachment-id`. Which fields tell you the reply went to a different appliance than the request?

**Task 2.** On `ctl`, write `/root/cloud/tgw-flowlogs.tf` and apply it; then make traffic from `web1` and, after about 20 seconds, read the records.

```bash on:ctl
cat > /root/cloud/tgw-flowlogs.tf <<'TF'
resource "aws_cloudwatch_log_group" "flow_tgw" {
  name = "flow-tgw"
}

resource "aws_flow_log" "tgw" {
  transit_gateway_id       = aws_ec2_transit_gateway.tgw.id
  log_destination_type     = "cloud-watch-logs"
  log_destination          = aws_cloudwatch_log_group.flow_tgw.arn
  iam_role_arn             = "arn:aws:iam::123456789012:role/flow-logs"
  max_aggregation_interval = 60
  tags                     = { Name = "flow-tgw" }
}
TF
cd /root/cloud && tofu apply -auto-approve -input=false -no-color
```

```bash on:web1
for i in 1 2 3 4; do curl -s -m 2 -o /dev/null http://10.40.2.10/; done
```

```bash on:ctl
flow-logs flow-tgw | awk '$20 == 80 || $19 == 80 {print $5, $34, $8, $9, $11, $15, $17 ":" $19, $18 ":" $20, $22}' | sort -u -k1,6
```

<details class="deeper"><summary>Going deeper: the arguments, and the awk command</summary>

- `transit_gateway_id`: the transit gateway to log, `aws_ec2_transit_gateway.tgw` from the series' start. `transit_gateway_attachment_id` instead would log one attachment only.
- `log_destination_type`, `log_destination`: CloudWatch Logs, the group's Amazon Resource Name (ARN). `iam_role_arn`: the role AWS would use to write to the group; the lab's cloud checks no permissions, so it only has to look like one.
- `max_aggregation_interval = 60`: the one value a transit gateway flow log accepts. No `traffic_type`: Terraform requires it only for a VPC, subnet or interface.
- `flow-logs flow-tgw` (a lab helper on `ctl`) prints the records the cloud delivered to the group, oldest first. `awk` keeps the Hypertext Transfer Protocol (HTTP) flow (`$19` or `$20`, the ports, equal to 80) and prints the attachment, the direction, the source and destination VPC, the destination subnet and zone, the two ends and the packet count; `sort -u -k1,6` keeps one line per attachment, direction, VPCs, subnet and zone.

</details>

From one of the lab's test runs, the awk summary, and then one full record from `flow-logs flow-tgw` (trimmed to that line):

```text
tgw-attach-260fd43ab7ed4f1fb egress vpc-f618cbd28bdca73eb vpc-76ee786ab1fe2edd4 subnet-90aeaabb78c8e0331 use1-az1 10.30.1.10:44330 10.40.2.10:80 2
tgw-attach-260fd43ab7ed4f1fb ingress vpc-76ee786ab1fe2edd4 vpc-f618cbd28bdca73eb subnet-cf1221dd598f45e2a use1-az1 10.40.2.10:80 10.30.1.10:44330 4
tgw-attach-490701d8334464bd7 ingress vpc-c02c8a67e62959fac vpc-f618cbd28bdca73eb subnet-73ce20840e24f44fb use1-az6 10.30.1.10:44330 10.40.2.10:80 2
tgw-attach-a44e1a073adb61b99 egress vpc-76ee786ab1fe2edd4 vpc-f618cbd28bdca73eb subnet-cf1221dd598f45e2a use1-az1 10.40.2.10:80 10.30.1.10:44330 4
tgw-attach-a44e1a073adb61b99 egress vpc-c02c8a67e62959fac vpc-f618cbd28bdca73eb subnet-73ce20840e24f44fb use1-az6 10.30.1.10:44330 10.40.2.10:80 2
tgw-attach-a44e1a073adb61b99 ingress vpc-f618cbd28bdca73eb vpc-76ee786ab1fe2edd4 subnet-90aeaabb78c8e0331 use1-az1 10.30.1.10:44330 10.40.2.10:80 2
```

```text
6 TransitGateway 123456789012 tgw-c76fa6062e538c313 tgw-attach-a44e1a073adb61b99 123456789012 123456789012 vpc-c02c8a67e62959fac vpc-f618cbd28bdca73eb subnet-436b143f605687ee6 subnet-73ce20840e24f44fb - - use1-az6 use1-az6 tgw-attach-490701d8334464bd7 10.30.1.10 10.40.2.10 44330 80 6 2 120 1798260630 1798260631 OK IPv4 0 0 0 0 2 us-east-1 egress - -
```

Your IDs differ. In this run `tgw-attach-490701d8334464bd7` was `vpc-web`'s attachment, `tgw-attach-260fd43ab7ed4f1fb` `vpc-app`'s and `tgw-attach-a44e1a073adb61b99` `vpc-insp`'s (`cloud-show tgw` names them); `vpc-f618cbd28bdca73eb` is `vpc-insp`. In this lab, zone ID `use1-az6` is us-east-1a and `use1-az1` is us-east-1b.

### What happened

The answer to the Predict: `tgw-dst-subnet-id` and `tgw-dst-az-id`. Read the two `egress` lines for `vpc-insp`'s attachment. `web1`'s request (port 44330 to 80) left the transit gateway for subnet `tgw-a`, in `use1-az6`.

`app1`'s replies (port 80 back to 44330) left for `tgw-b`, in `use1-az1`. One attachment and one flow, but two zones, so two appliances.

Look at what is missing too. The request came back out of `vpc-insp` (`ingress` from it, toward `vpc-app`), but no reply ever came back out toward `vpc-web`, because `fw2` dropped it.

The full record shows the rest of the version 6 fields: `tgw-pair-attachment-id`, the attachment on the other side of the hop (`vpc-web`'s), the account and region, and `-` for the interface fields the lab doesn't model.

```quiz
question: "Two egress records for vpc-insp's attachment: web1's request with tgw-dst-az-id use1-az6 (zone a), app1's reply with use1-az1 (zone b). What does that prove with appliance mode off?"
choices:
  - text: "The transit gateway sent the two directions of one flow through different zones of the same attachment, so to different appliances"
    correct: true
    why: "Without appliance mode each direction stays in the zone it entered: zone a for the request, zone b for the reply."
  - text: "The inspection VPC has two attachments"
    why: "The tgw-attachment-id is the same in both records: one attachment, with a network interface in each zone."
  - text: "fw2 forwarded the reply to fw1"
    why: "The appliances never pass traffic to each other; the records show the transit gateway's own choice of zone."
```

## Part 3 — Appliance mode on

**Why.** The transit gateway is the only place that sees both directions of every flow. Making it choose the same zone for both is the fix that needs no change in the appliances and no source address translation.

**How.** Appliance mode is an option of the inspection VPC's attachment, `appliance_mode_support = "enable"` in OpenTofu (`ApplianceModeSupport` in the Application Programming Interface (API)). With it on, a flow's zone in the inspection VPC comes from a hash of the flow, the same for its request and its reply, for the life of the flow (AWS, *How AWS Transit Gateway works*).

```show
title: "The same connection, appliance mode on"
text: "Simulated: the transit gateway hashes web1's flow to app1 and gives it zone b; the reply is hashed the same way."
simplifies: "The hash is shown as its result only; the VPC routers are folded into the transit gateway's links."
stage:
  nodes:
    web1: {at: [60, 140], kind: host, label: "web1 zone a"}
    hub: {at: [440, 140], kind: router, label: "transit gateway"}
    fw1: {at: [440, 0], kind: server, label: "fw1 zone a"}
    fw2: {at: [440, 300], kind: server, label: "fw2 zone b"}
    app1: {at: [820, 140], kind: host, label: "app1 zone b"}
  links: [web1-hub, hub-fw1, hub-fw2, hub-app1]
tables:
  "connection tables":
    columns: [appliance, web1 > app1:80]
    rows:
      - ["fw1", "none"]
      - ["fw2", "none"]
simulate:
  - caption: "The SYN enters in zone a. Appliance mode is on: the transit gateway hashes the flow and, for this one, picks zone b. fw2 records it."
    send: [{path: [web1, hub, fw2], label: "SYN", color: "#e8590c"}, {path: [fw2, hub, app1], label: "SYN", color: "#e8590c", at: 1.4}]
    tables: {"connection tables": {set: [["fw2", "SYN seen"]]}}
  - caption: "The SYN-ACK enters in zone b and hashes to the same zone b: fw2 again, which knows the flow and passes it."
    send: [{path: [app1, hub, fw2], label: "SYN-ACK", color: "#c2255c"}, {path: [fw2, hub, web1], label: "SYN-ACK", color: "#c2255c", at: 1.4}]
    tables: {"connection tables": {set: [["fw2", "established"]]}}
  - caption: "The next connection has a new source port, so a new hash: it may get zone a and fw1, both ways. In the end every flow crosses one appliance in both directions, and fw1 and fw2 share the work."
    send: [{path: [web1, hub, fw1], label: "next flow", color: "#1c7ed6"}]
```

**Predict.** With appliance mode on, the ping from `web1` to `app1` crosses the inspection VPC. `app1` sends its replies with a time to live (TTL) of 64, and each router that forwards a packet lowers it by one. What TTL does `web1` see, and what did it see before this lab?

**Task 3.** On `ctl`, set the variable to `enable` in `terraform.tfvars`, which every `tofu apply` in the folder reads, and apply.

```bash on:ctl
echo 'appliance_mode = "enable"' > /root/cloud/terraform.tfvars
cd /root/cloud && tofu apply
cloud-show tgw | grep vpc-insp
```

The plan changes one resource in place: the attachment's `appliance_mode_support`. Then:

```bash on:web1
ping -c 3 10.40.2.10
for i in $(seq 10); do curl -s -m 2 -o /dev/null -w "%{http_code}\n" http://10.40.2.10/; done
```

### What happened

Ten times `200`. The answer to the Predict: `ttl=57`. The reply crosses seven forwarding hops: `arouter`, `hub`, `irouter`, the appliance, `irouter` again, `hub` again, `wrouter`.

Before this lab it crossed three (`arouter`, `hub`, `wrouter`), so `web1` saw 61. The extra four are the trip through the inspection VPC, and that is what the check reads.

Compare the two appliances' counters now: both "new flows inspected" counters grow, and the drop counters stay where they were. Nothing changed on the appliances; only which zone the transit gateway chose for each reply.

```quiz
question: "Appliance mode is on. Why does AWS say to connect the inspection VPC to only one transit gateway?"
choices:
  - text: "Transit gateways don't share flow state, so a second one could send a flow's other direction to another appliance"
    correct: true
    why: "Each transit gateway keeps its own choice per flow; two gateways can't agree on one appliance."
  - text: "A VPC can have only one attachment"
    why: "The limit is about flow state, not about how many attachments a VPC may have."
  - text: "Appliance mode works only in one zone"
    why: "It works across zones; that is its purpose."
```

## Part 4 — Measure it: appliance mode off and on

**Why.** One working curl doesn't show what the setting does; two runs of the same traffic, one with each setting, do. Open the **Runs** tab.

**How.** The lever **Appliance mode on vpc-insp's attachment** runs the same `tofu apply` as Task 3 on `ctl`, with `enable` or `disable`, and waits a few seconds for the transit gateway to follow. A run then has `web1` open twelve connections to `app1`, one every 2 seconds, while `fw1`'s and `fw2`'s counters are read every 4 seconds. The tiles: connections completed and failed, new flows each appliance counted, and packets each dropped.

```show
title: "Two runs, one lever"
text: "Simulated: the same twelve connections, first with appliance mode off, then on."
simplifies: "Each run is shown as one step; the tiles are named, not filled in."
stage:
  nodes:
    ctl: {at: [60, 60], kind: host, label: "ctl: lever"}
    web1: {at: [60, 260], kind: host, label: "web1: 12 connections"}
    hub: {at: [420, 260], kind: router, label: "transit gateway"}
    fws: {at: [780, 260], kind: server, label: "fw1 + fw2 counters"}
  links: [ctl-hub, web1-hub, hub-fws]
simulate:
  - caption: "Run 1, lever off (disable). Pin it."
    send: [{from: ctl, to: hub, label: "appliance mode disable", color: "#1c7ed6"}, {path: [web1, hub, fws], label: "12 connections", color: "#e8590c", at: 1}]
  - caption: "Run 2, lever on (enable). The verdict compares its tiles with the pinned run's: completed, failed, and each appliance's new flows and drops."
    send: [{from: ctl, to: hub, label: "appliance mode enable", color: "#1c7ed6"}, {path: [web1, hub, fws], label: "12 connections", color: "#2b8a3e", at: 1}]
```

**Predict.** With the lever off, how many of the twelve connections complete, and which appliance's drop tile is above zero? With it on, how are the new flows split?

Set the lever to **Off (disable)**, apply and run; pin the run. Set it to **On (enable)**, apply and run again. Then press **Reset**, which puts appliance mode back on, the finished design.

### What happened

The verdict reads only the runs' numbers. What you should see: off, no connection completes, `fw1` counts the new flows, `fw2` the drops, because every request enters in zone a and every reply in zone b.

On, every connection completes, and the new flows are split between `fw1` and `fw2` as the hash fell, with no new drops. The design is the same in both runs; one attachment setting decides whether it works. That is the case AWS draws in its own documentation, measured.

```quiz
question: "With appliance mode off, all twelve flows failed here, not about half. Why?"
choices:
  - text: "Every request enters the transit gateway in zone a and every reply in zone b, so every flow is split between the two appliances"
    correct: true
    why: "web1 is in zone a and app1 in zone b: the split is the same for every flow, so every one fails."
  - text: "fw2 is broken"
    why: "fw2 drops exactly what it should: replies to connections it never saw."
  - text: "Twelve flows are too few to spread"
    why: "Without appliance mode there is no spreading: the zone comes from where each direction entered."
```

## The real cloud against what we built

| | AWS | Azure | Google Cloud | This lab |
|---|---|---|---|---|
| Central inspection | a transit gateway with a spoke table (`0.0.0.0/0` to the appliance VPC) and an appliance table | a hub virtual network with network virtual appliances (NVAs) behind an internal load balancer | static routes with an internal passthrough Network Load Balancer as next hop | `tgw-spokes`, `tgw-insp`, `fw1` and `fw2` |
| Same appliance both ways | appliance mode on the appliance VPC's attachment | when both directions cross the same internal load balancer, it picks the same NVA; designs with a public and an internal load balancer need source address translation | symmetric hashing: the same hash for both directions | appliance mode, a symmetric 5-tuple hash on `hub` |
| What breaks without it | the cross-zone reply reaches the other zone's appliance and is dropped | the two load balancers can't guarantee symmetry | a forwarding rule created before June 22, 2021 hashes without symmetry until it and its route are created again, so a flow's two directions aren't kept on one backend | every flow between zone a and zone b |

## Summary

- A central inspection VPC lets one set of appliances inspect traffic between many VPCs: the spokes' route table sends everything to it, and its own table knows the way back to each spoke.
- You attached the inspection VPC to the transit gateway in two zones, with each zone's attachment subnet routing to that zone's appliance.
- With appliance mode off, the transit gateway keeps each direction in the zone it came from, so web1's requests reached fw1, app1's replies reached fw2, and no connection opened.
- Each appliance did its job; they broke the connections together, because they share no state.
- Transit gateway flow logs proved the split without a login to an appliance: one attachment, one flow, and a different destination zone for each direction.
- Appliance mode picks the zone by a hash of the flow that is the same for both directions; turning it on made every connection complete with no change on the appliances.
- Between two hosts in the same zone the fault doesn't show, which is how it hides in testing.
- Appliance mode has conditions: only one transit gateway for the inspection VPC, and only for traffic that reaches it through that gateway.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Central inspection VPC | one VPC of appliances that the spokes send each other's traffic through | Concepts for this lab |
| Spoke table | the transit gateway route table whose one static default route leads to the appliance VPC | Concepts for this lab |
| Appliance table | the transit gateway route table that holds the spokes' propagated ranges | Concepts for this lab |
| VPC attachment | a VPC's connection to the transit gateway, with one subnet and one network interface per zone | Concepts for this lab |
| Appliance mode | the attachment setting that keeps both directions of a flow on one network interface | Concepts for this lab |
| Route order | the most specific route wins; for the same range, static before propagated | Concepts for this lab |
| Transit gateway flow log | flow records made at the transit gateway, each naming the attachment it was recorded for | Part 2 |
| Destination zone field | the record field that says which zone the packet went to next | Part 2 |
| Symmetric hash | a hash that gives the same result for a flow's request and its reply | Part 3 |

## Verify

```console
labctl check cloud-inspection-path-inspection-hub
```

## Security lens

- **Inspection you can't bypass.** The spokes reach each other only because `tgw-spokes` sends everything to `vpc-insp`; an attachment associated with another table, or a propagation into `tgw-spokes`, would skip the appliances. Review the transit gateway's associations and propagations as you review firewall rules: `cloud-show tgw`.
- **The appliances can fail closed.** If both appliances stop forwarding, the spokes lose each other entirely. That is the safe failure for payments traffic, but plan the capacity and health of the appliances like any other dependency.
- **Notice it.** A drop counter that grows on one appliance while the other counts the same flows as new is the signature of an asymmetric path, the one this lab produced. Watch `nft list chain inet fw forward` on both, or the Runs tab's tiles.
- **One policy.** Either appliance may carry any flow, so both must enforce the same rules.

## Further consideration

1. `inet`'s traffic to `web1` enters `vpc-web` through the internet gateway and is inspected behind the gateway load balancer, while `web1`'s traffic to `app1` is inspected behind the transit gateway. AWS warns that appliance mode can drop traffic that reaches the inspection VPC from another gateway, such as an internet gateway. How would you keep the two paths from ever sharing one flow?
2. AWS can create gateway load balancer endpoints for you when the transit gateway attaches one, with appliance mode turned on. What would change in `hub.tf` if the appliances were reached through such endpoints instead of `rt-tgw-a` and `rt-tgw-b`?

## Reference

- [AWS, *How AWS Transit Gateway works*](https://docs.aws.amazon.com/vpc/latest/tgw/how-transit-gateways-work.html): traffic kept in the source zone, the cross-zone appliance example and its two route tables, appliance mode's flow hash for both directions, one transit gateway per appliance VPC, Network Firewall and gateway load balancer attachments with appliance mode on, route evaluation order, the effect of enabling appliance mode on an existing attachment, stickiness only for traffic that originates toward the inspection VPC (Concepts, Parts 1 and 3, Further consideration)
- [AWS, *Building a Scalable and Secure Multi-VPC AWS Network Infrastructure*](https://docs.aws.amazon.com/whitepapers/latest/building-scalable-secure-multi-vpc-network-infrastructure/centralized-network-security-for-vpc-to-vpc-and-on-premises-to-vpc-traffic.html), "Centralized network security for VPC-to-VPC and on-premises to VPC traffic": a separate security VPC, addresses preserved, being selective to reduce costs, appliance mode for the return path (Concepts)
- [AWS, *Document history for transit gateways*](https://docs.aws.amazon.com/vpc/latest/tgw/doc-history.html): appliance mode added October 29, 2020 (Introduction)
- AWS Prescriptive Guidance, [*Security Reference Architecture: Infrastructure OU – Network account*](https://docs.aws.amazon.com/prescriptive-guidance/latest/security-reference-architecture/network.html): distributed, centralized and combined deployment models (Introduction)
- [AWS, *Amazon VPC attachments in Transit Gateway*](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-vpc-attachments.html): one subnet per Availability Zone, a network interface in each, appliance mode set from the console, CLI or API (Concepts, Part 3)
- [Terraform AWS provider, *aws_ec2_transit_gateway_vpc_attachment*](https://github.com/hashicorp/terraform-provider-aws/blob/main/website/docs/r/ec2_transit_gateway_vpc_attachment.html.markdown): `appliance_mode_support`, `disable` (default) or `enable` (Parts 1 and 3)
- [AWS, *Logging network traffic using Transit Gateway Flow Logs*](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-flow-logs.html): flow logs for transit gateways, the default format with every version 2 to 6 field, `tgw-attachment-id`, the source and destination VPC, subnet and zone fields, `flow-direction`, `-` for a field that doesn't apply (Part 2)
- [Terraform AWS provider, *aws_flow_log*](https://github.com/hashicorp/terraform-provider-aws/blob/main/website/docs/r/flow_log.html.markdown): `transit_gateway_id`, `transit_gateway_attachment_id`, `max_aggregation_interval` of 60 seconds for both (Part 2)
- [Microsoft Learn, *Deploy highly available NVAs*](https://learn.microsoft.com/en-us/azure/architecture/networking/guide/network-virtual-appliance-high-availability): the same NVA for both directions through one internal load balancer, source address translation where symmetry can't be guaranteed (comparison)
- [Google Cloud, *Internal passthrough Network Load Balancers as next hops*](https://docs.cloud.google.com/load-balancing/docs/internal/ilb-next-hop-overview): symmetric hashing for both directions, on forwarding rules created on or after June 22, 2021 (older ones re-created), session affinity choices that keep it (comparison)
