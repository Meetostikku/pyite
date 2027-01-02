# Segmentation: prod and dev reach shared, but not each other

## Introduction

**What segmentation is.** A transit hub joins many networks so that they can reach each other
(`cloud-transit-primer` tells the hub's story). That is also its risk: on a hub with one route table, every
spoke reaches every other, production and development included. **Segmentation** keeps groups of spokes
apart on one hub while each group still reaches what it needs, such as shared services. Amazon Web Services
(AWS) describes this design, isolated Virtual Private Clouds (VPCs) with shared services, as one of the
transit gateway scenarios it documents (AWS, *How AWS Transit Gateway works*). Google Cloud builds the same shape
into a Network Connectivity Center (NCC) hub's star topology, where edge spokes reach only center spokes
(Google Cloud, *Connectivity topologies*).

**Why route tables and not a second hub.** AWS's multi-VPC whitepaper says that typically one transit gateway per Region connects all
the VPCs, with its route tables isolating them where needed. It also gives the reasons for more than one
gateway: limiting the blast radius of a misconfiguration, keeping control-plane operations apart, and ease
of administration ([AWS whitepaper, *AWS Transit Gateway*](https://docs.aws.amazon.com/whitepapers/latest/building-scalable-secure-multi-vpc-network-infrastructure/transit-gateway.html)).
This lab takes the first road. The trade-off is in the word "missing" (Concepts: isolation is a missing route): a route table can only forward or not,
so it can't allow one port and refuse another. A rule that needs that is a firewall's job.

**Where this lab fits.** This is the second lab of the series `cloud-transit-hub`, after
`cloud-transit-hub-route-evaluation`. The default route you add here, toward the egress VPC, is the one
`cloud-transit-hub-centralized-egress` finishes, and `cloud-transit-hub-inter-region-peering` has to get
past this lab's blackhole.

## Before you start

- `cloud-transit-hub-route-evaluation`: this lab starts where it ended. The Virtual Private Network (VPN) is up, the data center announces only its Local Area Network (LAN), and every attachment is associated with `tgw-rt` and propagates into it.
- `cloud-transit-primer`, Part 2: association, propagation and the blackhole route on a transit gateway.
- OpenTofu's plan, apply and state: Part 3 renames a resource in the state.

## Scenario

An audit at Pellmoor Freight found that `dev1` can open connections to `prod1`: one transit gateway route table holds every Virtual Private Cloud (VPC)'s range, so every spoke reaches every other. The rule is simple: `vpc-prod` and `vpc-dev` must reach the shared services (`vpc-shared`) and the data center, never each other. You make that rule with the transit gateway's own route tables, no firewall. Then the network team wants the spokes' Internet traffic to go through `vpc-egress` (the next labs build it), and you make sure that route doesn't undo the rule.

| Node | Role | Addresses | Autonomous system (AS) |
|---|---|---|---|
| `ctl` | you: OpenTofu, `cloud-show` | `10.250.0.10` | |
| `api` | the cloud's Application Programming Interface (API): moto and cloudsync | `10.250.0.5` | |
| `hub` | transit gateway `tgw`: today `tgw-rt`, soon `rt-spokes` too, one VRF (virtual routing and forwarding table) each | `eth1` prod, `eth2` dev, `eth3` shared, `eth4` egress; VPN on `eth5` | 64512 |
| `prod1`, `dev1`, `shared1` | the spokes' virtual machines (VMs), web pages on port 80 | `10.1.1.10`, `10.2.1.10`, `10.3.1.10` | |
| `r-egress` | `vpc-egress`'s router (`10.4.0.0/16`), no VM yet | `10.255.4.0` | |
| `onprem` | the data center, LAN `192.168.10.0/24` over the VPN | `192.168.10.1` | 65010 |
| the other VPC routers, `natgw` (Network Address Translation, NAT), `igw`, `inet`, `hub2`, `r-west`, `west1`, `az-*` | as in the series; idle here | | |

## Concepts for this lab

**Isolation is a missing route.** Packets arriving from an attachment are looked up in the one route table that attachment is *associated* with. An attachment *propagates* its routes into any number of tables (Amazon Web Services (AWS), *Transit gateway route tables*). So two spokes are apart when the table they are associated with has no route to each other: no rule blocks anything, there is just nowhere to send the packet.

**Two tables, two directions.** A request from `prod1` to `shared1` is looked up in prod's table; the reply from `shared1` is looked up in shared's. Each table needs the range of the other end. AWS describes this design as isolated VPCs with shared services (AWS, *How AWS Transit Gateway works*).

**A blackhole route** is a static route that drops whatever matches it: `aws_ec2_transit_gateway_route` with `blackhole = true` and no attachment (Terraform AWS provider, *aws_ec2_transit_gateway_route*). Like any route it takes part in longest prefix match, so it drops only what nothing more specific claims.

**Why a blackhole for all of 10.0.0.0/8.** That block is the largest of the three private ranges reserved in
Request for Comments (RFC) 1918 (February 1996) for private internets
([RFC 1918 §3](https://www.rfc-editor.org/rfc/rfc1918.html#section-3)).
Pellmoor's VPCs are all drawn from it. One blackhole for the whole block covers every spoke that exists and
every spoke added later from the same plan, without anyone remembering to add a line.

## Part 1 — A second table for the spokes

**Why.** One table means one rule for everyone. Splitting the spokes from the shared services takes a second table, and the choice of which attachment propagates where.

**How.**

| Table | Associated (whose packets it looks up) | Propagated into it (what it can reach) |
|---|---|---|
| `rt-spokes` (new) | prod, dev | shared, the VPN |
| `tgw-rt` | shared, egress, the VPN | prod, dev, shared, egress, the VPN (as now) |

Start by proving the audit's finding:

```bash on:dev1
ping -c 2 -W 1 10.1.1.10
```

**Predict.** After the change, `prod1` sends to `dev1` (`10.2.1.10`). Which table is the packet looked up in, and what happens? And `shared1`'s reply to `prod1`: which table, and does it find a route?

**Task 1.** On `ctl`, create the route table `rt-spokes` with propagations from shared's attachment and the VPN's. Then associate prod and dev with it: in `transit.tf`, the association resource `vpc` picks `rt-spokes` for `prod` and `dev` and `tgw-rt` for the others. Apply.

```bash on:ctl
cat > /root/cloud/segments.tf <<'TF'
resource "aws_ec2_transit_gateway_route_table" "spokes" {
  transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  tags               = { Name = "rt-spokes" }
}

resource "aws_ec2_transit_gateway_route_table_propagation" "spokes_shared" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.vpc["shared"].id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.spokes.id
}

resource "aws_ec2_transit_gateway_route_table_propagation" "spokes_vpn" {
  transit_gateway_attachment_id  = aws_vpn_connection.dc.transit_gateway_attachment_id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.spokes.id
}
TF
awk '/route_table_association" "vpc"/ {a = 1}
     a && /transit_gateway_route_table_id/ {
       sub(/= .*/, "= contains([\"prod\", \"dev\"], each.key) ? aws_ec2_transit_gateway_route_table.spokes.id : aws_ec2_transit_gateway_route_table.main.id"); a = 0 }
     {print}' /root/cloud/transit.tf > /tmp/transit.tf && mv /tmp/transit.tf /root/cloud/transit.tf
grep -A4 'route_table_association" "vpc"' /root/cloud/transit.tf
cd /root/cloud && tofu apply
```

The `awk` line changes one line of `transit.tf`, the association's `transit_gateway_route_table_id`, to a conditional: `contains(["prod", "dev"], each.key)` is true for those two entries of the `for_each`. You can make the same edit in an editor.

OpenTofu plans to change two associations: an attachment is associated with exactly one route table (AWS, *Transit gateway route tables*), so moving it removes the old association and makes the new one. Then read the result:

```bash on:ctl
cloud-show tgw
cloud-show routes rt-spokes
```

```bash on:hub
ip route show vrf rt-spokes
```

```bash on:prod1
curl -s -m 3 http://10.3.1.10/
ping -c 2 -W 1 10.2.1.10
```

```show
title: "prod1's ping to shared1 on shared's attachment, live"
text: "Live, after Task 1: press Live, then run the test \"prod1 to everyone\". Only the ping to shared1 shows up on vpc-shared's attachment link (hub's eth3): the one to dev1 never leaves the hub, because rt-spokes has no route for it."
live:
  link: hub:eth3
  filter: ICMP
  label: ICMP
  color: "#1c7ed6"
  after: 1
```

### What happened

```show
title: "Two tables: the request and the reply look in different places"
text: "Simulated: prod and dev are associated with rt-spokes, shared with tgw-rt. Follow which table each lookup happens in."
simplifies: "Only the spokes' ranges are listed; the VPN and the egress VPC are left out of the drawing."
stage:
  nodes:
    prod: {at: [80, 80], kind: host, label: "prod1 10.1.1.10"}
    dev: {at: [80, 300], kind: host, label: "dev1 10.2.1.10"}
    hub: {at: [420, 190], kind: router, label: "hub"}
    shared: {at: [760, 190], kind: host, label: "shared1 10.3.1.10"}
  links: [prod-hub, dev-hub, hub-shared]
tables:
  "rt-spokes (prod, dev)":
    columns: [prefix, from]
    rows:
      - ["10.3.0.0/16", "shared, propagated"]
      - ["192.168.10.0/24", "the VPN, propagated"]
  "tgw-rt (shared, egress, VPN)":
    columns: [prefix, from]
    rows:
      - ["10.1.0.0/16", "prod, propagated"]
      - ["10.2.0.0/16", "dev, propagated"]
      - ["10.3.0.0/16", "shared, propagated"]
simulate:
  - caption: "prod1 sends to shared1. The packet arrives from prod's attachment, so it is looked up in rt-spokes, which has shared's range."
    send: [{path: [prod, hub, shared], label: "10.1.1.10 → 10.3.1.10", color: "#e8590c"}]
  - caption: "shared1's reply arrives from shared's attachment and is looked up in tgw-rt, where prod's range is."
    send: [{path: [shared, hub, prod], label: "reply", color: "#c2255c"}]
  - caption: "prod1 sends to dev1. rt-spokes has no route for 10.2.0.0/16: the hub drops it. Isolation without a filter."
    send: [{from: prod, to: hub, label: "10.1.1.10 → 10.2.1.10", color: "#e8590c", drop: "no route in rt-spokes"}]
```

The answer to the Predict: the request is looked up in `rt-spokes`, which has no route for `10.2.0.0/16`, so the hub drops it. The reply from `shared1` is looked up in `tgw-rt`, which still has prod's range from prod's propagation, so it gets back. That is why `tgw-rt` keeps every propagation: it is the table for the shared side. On the hub, `ip route show vrf rt-spokes` lists the two propagated routes; prod's and dev's links are members of that VRF.

```quiz
question: "You remove prod's propagation into tgw-rt by mistake. What breaks?"
choices:
  - text: "prod1 still sends to shared1, but shared1's replies find no route back to prod"
    correct: true
    why: "The reply is looked up in tgw-rt, shared's table. Without prod's propagated range there, it is dropped."
  - text: "prod1 can no longer send to shared1"
    why: "prod's request is looked up in rt-spokes, which still has shared's range."
  - text: "Nothing: rt-spokes has prod's range"
    why: "rt-spokes never had prod's range; only shared and the VPN propagate into it."
```

## Part 2 — A default route, and the blackhole that guards it

**Why.** The spokes will reach the Internet through `vpc-egress`. The usual way is one static default route in the spokes' table to the egress VPC's attachment. That route matches every destination, including the one Part 1 left out on purpose.

**Predict.** You add a static `0.0.0.0/0` to `vpc-egress`'s attachment in `rt-spokes`. Where does `prod1`'s packet to `dev1` go now? And after you also add a blackhole for `10.0.0.0/8`: where do packets to `dev1`, to `shared1` and to the data center (`192.168.10.1`) go?

**Task 2.** On `ctl`, add the default route to `vpc-egress`'s attachment and a blackhole route for `10.0.0.0/8`, both in `rt-spokes`, and apply.

```bash on:ctl
cat > /root/cloud/segments-egress.tf <<'TF'
resource "aws_ec2_transit_gateway_route" "spokes_default" {
  destination_cidr_block         = "0.0.0.0/0"
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.vpc["egress"].id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.spokes.id
}

resource "aws_ec2_transit_gateway_route" "spokes_no_10" {
  destination_cidr_block         = "10.0.0.0/8"
  blackhole                      = true
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.spokes.id
}
TF
cd /root/cloud && tofu apply
cloud-show routes rt-spokes
```

```bash on:hub
ip route show vrf rt-spokes
ip route get 10.2.1.10 vrf rt-spokes
ip route get 10.3.1.10 vrf rt-spokes
```

### What happened

```show
title: "The default route would leak; the blackhole stops it"
text: "Simulated: rt-spokes gets a static default route to the egress VPC, then a blackhole for 10.0.0.0/8."
simplifies: "The egress VPC is one box; whether it would send the packet on depends on its own route tables, which the next lab builds."
stage:
  nodes:
    prod: {at: [80, 80], kind: host, label: "prod1"}
    dev: {at: [80, 300], kind: host, label: "dev1"}
    hub: {at: [420, 190], kind: router, label: "hub: rt-spokes"}
    shared: {at: [760, 60], kind: host, label: "shared 10.3.0.0/16"}
    egress: {at: [760, 320], kind: host, label: "egress 10.4.0.0/16"}
  links: [prod-hub, dev-hub, hub-shared, hub-egress]
tables:
  "rt-spokes (prod, dev)":
    columns: [prefix, target]
    rows:
      - ["10.3.0.0/16", "shared"]
      - ["192.168.10.0/24", "the VPN"]
simulate:
  - caption: "The static default route is added. Now 10.2.1.10 matches 0.0.0.0/0, and prod's packet to dev goes to the egress VPC."
    tables: {"rt-spokes (prod, dev)": {set: [["0.0.0.0/0", "egress (static)"]]}}
    send: [{path: [prod, hub, egress], label: "to 10.2.1.10", color: "#c92a2a"}]
  - caption: "A blackhole for 10.0.0.0/8 is more specific than the default: dev's addresses hit it and are dropped."
    tables: {"rt-spokes (prod, dev)": {set: [["10.0.0.0/8", "blackhole (static)"]]}}
    send: [{from: prod, to: hub, label: "to 10.2.1.10", color: "#e8590c", drop: "blackhole 10.0.0.0/8"}]
  - caption: "shared's 10.3.0.0/16 is more specific still, so shared1 is reached as before; the data center's range is outside 10.0.0.0/8."
    send: [{path: [prod, hub, shared], label: "to 10.3.1.10", color: "#2b8a3e"}]
```

The answer to the Predict: with only the default route, the hub sends `prod1`'s packet for `dev1` to `vpc-egress`.

Today `vpc-egress` has no route on, so it drops it there; in the next lab it gets routes back to the transit gateway for its NAT gateway's replies, and the packet would come back to the hub from `vpc-egress`'s attachment, be looked up in `tgw-rt`, and reach `dev1`. Isolation would be gone without anyone touching `rt-spokes` again.

With the blackhole, longest prefix match sorts it out: `10.2.1.10` matches the `/8` blackhole before the `/0`, `10.3.1.10` matches shared's `/16` before the `/8`, and `192.168.10.1` is outside `10.0.0.0/8` and takes the VPN's route. `ip route get 10.2.1.10 vrf rt-spokes` shows no next hop for it: a blackhole route has none.

```quiz
question: "A new spoke, vpc-data 172.16.0.0/16, is attached and associated with rt-spokes but doesn't propagate there. Can prod1 reach it?"
choices:
  - text: "prod's packets go to the egress VPC by the default route: 172.16.0.0/16 is outside the 10.0.0.0/8 blackhole"
    correct: true
    why: "The blackhole covers only 10.0.0.0/8. A range outside it falls to the default route, so the guard must cover every internal range."
  - text: "No: rt-spokes has no route for it"
    why: "It has the default route, which matches every destination with no better route."
  - text: "Yes, directly, because they share a table"
    why: "Sharing a table only means their packets are looked up in it; without vpc-data's range in it, prod's packets can't go there directly."
```

## Part 3 — Every internal range, in one list

**Why.** Part 2's quiz found the gap: the blackhole covers `10.0.0.0/8` only. Pellmoor's acquisitions brought a `172.16.0.0/12` network, and the data center uses `192.168.0.0/16`. A spoke in either range, attached tomorrow, would reach the others through the default route. The guard has to cover every internal range, and the list of internal ranges shouldn't be typed again in every table that needs it.

**How.** A **managed prefix list** is a named set of address ranges that route tables and security groups refer to by its id; change the list and everything that refers to it follows (Amazon VPC User Guide, *Prefix lists*). A transit gateway route table can refer to one too: a *prefix list reference*, whose type is **Active** (to an attachment) or **Blackhole**, and "each entry in the prefix list is represented as a route in your transit gateway route table" (AWS, *Create a route table prefix list reference*). One reference with type Blackhole in `rt-spokes` is the AWS way to drop every internal range.

**What this lab does instead.** The lab's cloud API (moto 5.2.7) has managed prefix lists but no transit gateway prefix list references, so `aws_ec2_transit_gateway_prefix_list_reference` would fail here.

The code below keeps the list once, in a `locals` block, makes the managed prefix list from it, and expands the same list into one blackhole route per entry with `for_each`. The routes on the hub are exactly what a reference would give you, one per entry; the difference is that adding a range means `tofu apply`, not just an edit of the list.

| | AWS, with a prefix list reference | This lab |
|---|---|---|
| where the ranges are kept | the managed prefix list | `local.internal_ranges`, and the managed prefix list made from it |
| what `rt-spokes` holds | one reference, type Blackhole; one route per entry | one `aws_ec2_transit_gateway_route` per entry, `blackhole = true` |
| adding `100.64.0.0/10` | add an entry to the list | add it to `local.internal_ranges` and apply |

**Predict.** `192.168.0.0/16` becomes a blackhole in `rt-spokes`. The data center's LAN, `192.168.10.0/24`, is inside it. Does `prod1` still reach `192.168.10.1`? And where does a packet for `172.16.5.5` go now?

**Task 3.** On `ctl`, write `/root/cloud/segments-guard.tf` with the internal ranges, the managed prefix list `internal-ranges` and one blackhole route per range in `rt-spokes`. Remove Task 2's `spokes_no_10` resource from `segments-egress.tf`: its route is now the list's first entry, and a `moved` block tells OpenTofu so. Apply.

```bash on:ctl
cat > /root/cloud/segments-guard.tf <<'TF'
# Task 3: the company's internal ranges, written once. The managed prefix list is what other route tables and
# security groups can refer to; the blackhole routes below are made from the same list.
locals {
  internal_ranges = ["10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16"]
}

resource "aws_ec2_managed_prefix_list" "internal" {
  name           = "internal-ranges"
  address_family = "IPv4"
  max_entries    = 5
  dynamic "entry" {
    for_each = local.internal_ranges
    content {
      cidr        = entry.value
      description = "internal range (RFC 1918)"
    }
  }
}

# One blackhole per internal range in rt-spokes. In AWS a single prefix list reference in rt-spokes does this
# (aws_ec2_transit_gateway_prefix_list_reference, blackhole = true); the lab's API doesn't have that call, so
# the code expands the same list into one route per entry.
resource "aws_ec2_transit_gateway_route" "spokes_guard" {
  for_each                       = toset(local.internal_ranges)
  destination_cidr_block         = each.value
  blackhole                      = true
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.spokes.id
}

# the 10.0.0.0/8 blackhole from Task 2 is now the list's first entry: move it in the state instead of
# deleting and creating the same route
moved {
  from = aws_ec2_transit_gateway_route.spokes_no_10
  to   = aws_ec2_transit_gateway_route.spokes_guard["10.0.0.0/8"]
}
TF
awk '/resource "aws_ec2_transit_gateway_route" "spokes_no_10"/ {s = 1}
     s && /^}/ {s = 0; next}
     !s {print}' /root/cloud/segments-egress.tf > /tmp/e.tf && mv /tmp/e.tf /root/cloud/segments-egress.tf
cd /root/cloud && tofu plan
```

The `awk` line deletes the `spokes_no_10` block (from its `resource` line to its closing `}`). The `moved` block is how OpenTofu renames a resource in its state: without it, the plan would delete the old `10.0.0.0/8` route and create a new one, and for a moment `rt-spokes` would have no guard at all. Read the plan before you apply: it should create the prefix list and two routes, and say that `spokes_no_10` "has moved to" `spokes_guard["10.0.0.0/8"]`.

The end of the plan, in our capture:

```text
  # aws_ec2_transit_gateway_route.spokes_no_10 has moved to aws_ec2_transit_gateway_route.spokes_guard["10.0.0.0/8"]
    resource "aws_ec2_transit_gateway_route" "spokes_guard" {
        id                             = "tgw-rtb-b65e1b34895b240be_10.0.0.0/8"
        # (4 unchanged attributes hidden)
    }

  # aws_ec2_transit_gateway_route.spokes_guard["172.16.0.0/12"] will be created
  + resource "aws_ec2_transit_gateway_route" "spokes_guard" {
      + blackhole                      = true
      + destination_cidr_block         = "172.16.0.0/12"
      + id                             = (known after apply)
      + region                         = "us-east-1"
      + transit_gateway_route_table_id = "tgw-rtb-b65e1b34895b240be"
    }

  # aws_ec2_transit_gateway_route.spokes_guard["192.168.0.0/16"] will be created
  + resource "aws_ec2_transit_gateway_route" "spokes_guard" {
      + blackhole                      = true
      + destination_cidr_block         = "192.168.0.0/16"
      + id                             = (known after apply)
      + region                         = "us-east-1"
      + transit_gateway_route_table_id = "tgw-rtb-b65e1b34895b240be"
    }

Plan: 3 to add, 0 to change, 0 to destroy.
```

Three to add: the prefix list (its entries are above this excerpt) and two routes. The `10.0.0.0/8` route is not among them: it "has moved", with its `id` unchanged.

```bash on:ctl
cd /root/cloud && tofu apply
cloud-show routes rt-spokes
```

```text
rt-spokes (tgw-rtb-b65e1b34895b240be):
  0.0.0.0/0          static     active    tgw-attach-3d1f0caf59f9dc7f9 (vpc)
  10.0.0.0/8         static     blackhole -
  172.16.0.0/12      static     blackhole -
  192.168.0.0/16     static     blackhole -
```

```bash on:hub
ip route show vrf rt-spokes
ip route get 172.16.5.5 vrf rt-spokes
ip route get 192.168.10.1 vrf rt-spokes
```

```text
default via 10.255.4.0 dev eth4 onlink
blackhole 10.0.0.0/8
10.3.0.0/16 via 10.255.3.0 dev eth3 onlink
10.255.1.0/31 dev eth1 proto kernel scope link src 10.255.1.1
10.255.2.0/31 dev eth2 proto kernel scope link src 10.255.2.1
blackhole 172.16.0.0/12
blackhole 192.168.0.0/16
192.168.10.0/24 nhid 91 proto bgp metric 20
	nexthop via 169.254.10.2 dev vpn0t1 weight 1
	nexthop via 169.254.10.6 dev vpn0t2 weight 1
```

```text
RTNETLINK answers: Invalid argument
192.168.10.1 via 169.254.10.6 dev vpn0t2 table 202 src 10.255.1.1 uid 0
    cache
```

`RTNETLINK answers: Invalid argument` is how `ip route get` reports a destination whose best route is a blackhole: there is no next hop to print. `192.168.10.1` still goes out a VPN tunnel.

And from `prod1`, to shared, dev and the data center:

```bash on:prod1
for d in 10.3.1.10 10.2.1.10 192.168.10.1; do printf "%s " $d; ping -c 1 -W 1 $d >/dev/null && echo answers || echo "no answer"; done
```

```text
10.3.1.10 answers
10.2.1.10 no answer
192.168.10.1 answers
```

```show
title: "Three blackholes, and the routes that still win"
text: "Simulated: rt-spokes after Task 3. Every internal range is a blackhole; anything more specific still wins."
simplifies: "Only the routes that contain the three destinations are listed."
stage:
  nodes:
    prod: {at: [80, 190], kind: host, label: "prod1"}
    hub: {at: [420, 190], kind: router, label: "hub: rt-spokes"}
    dc: {at: [760, 60], kind: host, label: "DC 192.168.10.0/24"}
    egress: {at: [760, 320], kind: host, label: "egress (default route)"}
  links: [prod-hub, hub-dc, hub-egress]
tables:
  "rt-spokes (prod, dev)":
    columns: [prefix, target]
    rows:
      - ["0.0.0.0/0", "egress (static)"]
      - ["10.0.0.0/8", "blackhole"]
      - ["172.16.0.0/12", "blackhole"]
      - ["192.168.0.0/16", "blackhole"]
      - ["192.168.10.0/24", "the VPN, propagated"]
simulate:
  - caption: "prod1 sends to 172.16.5.5, a range a future spoke may use. Before Task 3 the default route took it to the egress VPC; now the /12 blackhole is longer, and the hub drops it."
    send: [{from: prod, to: hub, label: "to 172.16.5.5", color: "#e8590c", drop: "blackhole 172.16.0.0/12"}]
  - caption: "prod1 sends to the data center, 192.168.10.1. The VPN's /24 is longer than the /16 blackhole, so it wins: the guard never hides a range somebody announces."
    send: [{path: [prod, hub, dc], label: "to 192.168.10.1", color: "#2b8a3e"}]
  - caption: "A packet to 8.8.8.8 matches only the default route, and goes on to the egress VPC: the Internet is the one thing the default route is for."
    send: [{path: [prod, hub, egress], label: "to 8.8.8.8", color: "#1c7ed6"}]
```

### What happened

The Predict: yes, `prod1` still reaches the data center. Longest prefix match runs first, and the VPN's propagated `192.168.10.0/24` is longer than the `/16` blackhole, so every announced range inside a guarded block still wins; only addresses that no longer route anywhere fall into the blackhole.

A packet for `172.16.5.5` is dropped on the hub instead of going to `vpc-egress`. A guard built from a list grows with the list: add a range once and every table that is made from it gets the route.

```quiz
question: "Pellmoor adds 100.64.0.0/10 to its internal ranges. In AWS, with a prefix list reference of type Blackhole in rt-spokes, what do you change?"
choices:
  - text: "Only the prefix list: add the entry, and rt-spokes gets a route for it"
    correct: true
    why: "Each entry of a referenced prefix list is represented as a route in the transit gateway route table; the reference itself doesn't change."
  - text: "rt-spokes: add a blackhole route for 100.64.0.0/10 next to the reference"
    why: "That is what this lab's code does, because its API has no references. With a reference, the list is the one place to change."
  - text: "Nothing: a blackhole reference covers every private range"
    why: "It covers exactly the list's entries, no more."
```

<details class="deeper"><summary>Going deeper: a third table, for shared</summary>

`vpc-shared` is associated with `tgw-rt`, which holds every range: prod's, dev's, egress's and the data center's. Shared needs only prod and dev (its clients) and perhaps the data center. If a server in shared is taken over, `tgw-rt` lets it reach `vpc-egress` and, through it, the Internet, and every other spoke.

A third table, `rt-shared`, would hold only what shared must reach: propagations from prod and dev (and the VPN), nothing from egress, and no default route. Shared's attachment moves to it; `tgw-rt` stays for egress and the VPN. The cost is one more table to read when a flow breaks: the request from prod is looked up in `rt-spokes`, shared's reply in `rt-shared`, and each must hold the other's range. AWS's isolated VPCs with shared services scenario keeps two tables; a third is the same tool used once more (AWS, *How AWS Transit Gateway works*).

</details>

## Three clouds compared

| | AWS (this lab) | Azure | Google Cloud |
|---|---|---|---|
| How spokes are kept apart | a separate transit gateway route table for the spokes: association and propagation | VNet peering is nontransitive: spokes reach each other only through an appliance in the hub, which decides (hub-spoke reference architecture); in Virtual WAN (wide area network), route tables with association and propagation | Network Connectivity Center star topology: edge spokes reach only center spokes |
| What decides the reply's path | the table of the attachment the reply arrives from | the effective routes of the reply's subnet | the routes of the hub's groups |
| The guard against a default route | a blackhole route that is more specific than the default | user-defined routes in each spoke, and the appliance's own policy | the topology: chosen when the hub is created, not changed afterward |
| What this lab builds | one VRF per route table on `hub`, routes leaked between VRFs, `ip route replace blackhole` | | |

Sources: AWS, *How AWS Transit Gateway works*; Azure Architecture Center, *Hub-spoke network topology in Azure*; Microsoft Learn, *About virtual hub routing*; Google Cloud, *Connectivity topologies*.

## Summary

- Two spokes are kept apart when the table they are associated with has no route to the other; no rule blocks anything.
- You moved prod and dev to a second route table that knows only the shared services and the data center, and prod could no longer reach dev.
- A request is looked up in the sender's table and the reply in the responder's, so the shared side's table still needs the ranges of prod and dev.
- A static default route matches every destination, including the one left out on purpose, so it can undo the isolation.
- A blackhole route for the internal range is more specific than the default route and drops that traffic, while still more specific routes keep working.
- You wrote the internal ranges once and made one blackhole route per range from that list, so a new range is added in one place.
- Route tables can forward or not, but they cannot allow one port and refuse another; that takes a firewall.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Association | the one route table in which an attachment's incoming packets are looked up | Concepts for this lab |
| Propagation | puts an attachment's routes into any number of route tables | Concepts for this lab |
| Segmentation | keeping groups of spokes apart with separate route tables | Part 1 |
| Blackhole route | a static route that drops whatever matches it | Concepts for this lab |
| Default route | the route for 0.0.0.0/0, which matches every destination | Part 2 |
| Managed prefix list | a named set of address ranges that route tables and security groups refer to by its id | Part 3 |
| Prefix list reference | a prefix list used in a transit gateway route table, with one route per entry | Part 3 |
| Moved block | tells OpenTofu that a resource has a new name, so it is not deleted and created again | Part 3 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check cloud-transit-hub-segmentation
```

## Security lens

- **Routing segmentation is not a firewall.** It decides where packets can go, not what they carry, and one wrong propagation or static route undoes it (Part 2 showed how). Keep security groups on the VMs as the second layer: here they allow only ping and port 80 from internal ranges.
- **Guard every internal range, from one list.** A blackhole for `10.0.0.0/8` protects only `10.x` spokes; Part 3 adds `172.16.0.0/12` and `192.168.0.0/16` from one list, so the next range is added once, not forgotten in one table.
- **Review the tables, not just the code.** `cloud-show routes rt-spokes` lists what the API holds; compare it with what the design says after every change.

## Further consideration

1. The Going deeper fold in Part 3 gives shared a table of its own. What would break first if shared also needed to reach the Internet through `vpc-egress`, and which route would you add where?
2. Part 3's list now guards `rt-spokes`. Where else in this design would the same list help (the spokes' own subnet route tables, security groups), and who should be allowed to change it?

## Reference

- AWS, [*Transit gateway route tables*](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-route-tables.html): association, propagation, static and blackhole routes.
- AWS, [*How AWS Transit Gateway works*](https://docs.aws.amazon.com/vpc/latest/tgw/how-transit-gateways-work.html): route tables, association and propagation, blackhole routes; the isolated VPCs with shared services scenario; route evaluation order.
- Terraform AWS provider: [`aws_ec2_transit_gateway_route`](https://github.com/hashicorp/terraform-provider-aws/blob/main/website/docs/r/ec2_transit_gateway_route.html.markdown) (`blackhole`), [`aws_ec2_transit_gateway_route_table_association`](https://github.com/hashicorp/terraform-provider-aws/blob/main/website/docs/r/ec2_transit_gateway_route_table_association.html.markdown), [`aws_ec2_transit_gateway_route_table_propagation`](https://github.com/hashicorp/terraform-provider-aws/blob/main/website/docs/r/ec2_transit_gateway_route_table_propagation.html.markdown).
- AWS, [*Create a route table prefix list reference*](https://docs.aws.amazon.com/vpc/latest/tgw/create-prefix-list-reference.html): a prefix list in a transit gateway route table, type Active or Blackhole, one route per entry (Part 3)
- Amazon VPC User Guide, [*Prefix lists*](https://docs.aws.amazon.com/vpc/latest/userguide/managed-prefix-lists.html): managed prefix lists, referenced by id (Part 3)
- OpenTofu, [*Refactoring: moved blocks*](https://opentofu.org/docs/language/modules/develop/refactoring/): renaming a resource in the state without destroying it (Part 3)
- Azure Architecture Center, [*Hub-spoke network topology in Azure*](https://learn.microsoft.com/en-us/azure/architecture/networking/architecture/hub-spoke): nontransitive peering, spoke-to-spoke through an appliance.
- Microsoft Learn, [*About virtual hub routing*](https://learn.microsoft.com/en-us/azure/virtual-wan/about-virtual-hub-routing): association, propagation, route tables.
- Google Cloud, [*Connectivity topologies*](https://docs.cloud.google.com/network-connectivity/docs/network-connectivity-center/concepts/connectivity-topologies): mesh and star, center and edge groups.
- AWS whitepaper, [*AWS Transit Gateway*](https://docs.aws.amazon.com/whitepapers/latest/building-scalable-secure-multi-vpc-network-infrastructure/transit-gateway.html): one transit gateway per Region with route tables to isolate, the reasons for several gateways (Introduction)
- RFC 1918, [*Address Allocation for Private Internets*](https://www.rfc-editor.org/rfc/rfc1918.html), Y. Rekhter, B. Moskowitz, D. Karrenberg, G. J. de Groot, E. Lear, February 1996, §3: the three private blocks (Concepts)
