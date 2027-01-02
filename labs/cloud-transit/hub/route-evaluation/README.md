# Route evaluation: one prefix, several sources, one winner

## Introduction

**What this lab is about.** A transit hub is one router that many networks attach to; `cloud-transit-primer`
tells its story, and `cloud-transit-reading-route-order` lists the order Amazon Web Services (AWS) documents
for choosing between routes. This lab puts that order to work. You connect a data center to the hub with a
site-to-site Virtual Private Network (VPN), an encrypted tunnel over the Internet, and the data center
still announces two leftovers from the time the shared services lived there: an old summary, and a more
specific prefix for servers that have since moved to the cloud. The hub already has routes for both. Before
you connect, you predict which route wins for each one.

**An old problem in a new place.** A summary that still covers a range that has moved is a situation the
Classless Inter-Domain Routing (CIDR) specification, Request for Comments (RFC) 4632, describes: an
organization that changes provider without renumbering has "the effect of 'punching a hole'" in the old
provider's aggregate, and the specific route is preferred "because it is a longer match"
([RFC 4632 §4.1](https://www.rfc-editor.org/rfc/rfc4632.html#section-4.1)). To keep aggregation efficient, the
same RFC recommends that such an organization eventually move into its new provider's address space. The data center's
two leftovers are that story inside one company: the summary and a more specific prefix, still announced
after the servers moved.

**Where it's used today.** This is the everyday hybrid case. AWS's multi-VPC whitepaper describes attaching
all of an organization's hybrid connectivity, VPN and Direct Connect connections, to a single transit gateway
next to its Virtual Private Clouds (VPCs), so the routes from the data center and the routes from the cloud
meet in one place
([AWS whitepaper, *AWS Transit Gateway*](https://docs.aws.amazon.com/whitepapers/latest/building-scalable-secure-multi-vpc-network-infrastructure/transit-gateway.html)).
Direct Connect is AWS's private circuit service.

**Where this lab fits.** This is the first lab of the series `cloud-transit-hub` in the module *Transit at
scale*. All six labs run one company's network, Pellmoor Freight, on one topology. Next,
`cloud-transit-hub-segmentation` keeps prod and dev apart on the same hub.

## Before you start

- `cloud-transit-reading-route-order`: the order Amazon Web Services (AWS) documents for routes to one prefix on a transit gateway route table. This lab checks it on a running hub.
- `cloud-transit-primer`: route tables, association and propagation on a transit gateway.
- `platform-cloud-connect-hybrid-vpn`: a route-based Virtual Private Network (VPN) from a data center to a transit gateway, built by hand, with Border Gateway Protocol (BGP) over its tunnel into a hub route table. Task 1 makes the same thing with OpenTofu and explains each resource; `cloud-hybrid` later goes deeper (two tunnels, failover, private circuits).

## Scenario

Pellmoor Freight runs four Virtual Private Clouds (VPCs) on one transit gateway: `vpc-prod` (`10.1.0.0/16`), `vpc-dev` (`10.2.0.0/16`), `vpc-shared` (`10.3.0.0/16`, the shared services) and `vpc-egress` (`10.4.0.0/16`, for later). All four are attached, associated with the route table `tgw-rt`, and propagate their ranges into it. The shared services used to live in the company's data center, which still announces two leftovers of that time: the old summary `10.3.0.0/16`, and `10.3.1.0/24`, the subnet whose servers moved to `vpc-shared` last month. The old server at `10.3.1.10` still answers pings there. Today you connect the data center with a site-to-site VPN. Before you do, predict where each prefix will go.

| Node | Role | Addresses | Autonomous system (AS) |
|---|---|---|---|
| `ctl` | you: OpenTofu, `cloud-show`, `vpn-config` | `10.250.0.10` (provider control network) | |
| `api` | the cloud's Application Programming Interface (API): moto and cloudsync | `10.250.0.5` | |
| `hub` | transit gateway `tgw`, route table `tgw-rt` (a VRF, virtual routing and forwarding table) | attachments on `eth1`–`eth4`; VPN endpoints `203.0.113.2` and `.3` on `eth5` | 64512 |
| `r-prod`, `r-dev`, `r-shared`, `r-egress` | each VPC's router (the cloud's software-defined network) | attachment links `10.255.1.0`–`10.255.4.0` | |
| `prod1`, `dev1`, `shared1` | one virtual machine (VM) per spoke, each serves "hello from" its name on port 80 | `10.1.1.10`, `10.2.1.10`, `10.3.1.10` | |
| `inet` | the Internet | `203.0.113.1`, `198.51.100.0` | |
| `onprem` | the data center's router, the VPN's *customer gateway*; its tunnels are set up already | `198.51.100.10` on `lo`; Local Area Network (LAN) `192.168.10.1`; the old server's `10.3.1.10` | 65010 |
| `natgw`, `igw`, `hub2`, `r-west`, `west1`, `az-*` | later labs of this series; idle here | | |

## Concepts for this lab

**Two questions, in a fixed order.** For a packet's destination, a transit gateway route table first takes the most specific route that contains it: longest prefix match. Only when several routes have *the same* prefix does the source of each route matter. AWS documents that second order: static routes first, then (among others) VPC-propagated routes, then Direct Connect gateway-propagated routes, then Site-to-Site VPN-propagated routes (AWS, *How AWS Transit Gateway works*, "Route evaluation order"). `cloud-transit-reading-route-order` has the full list.

**Static over propagated, and the hidden loser.** When a static route and a propagated route share a destination, AWS leaves the propagated route out of the table until the static route is removed. The table shows only the preferred route for each prefix (same page). So an empty-looking table can have a backup waiting.

**How this lab builds the order.** `hub` is Linux with one VRF per route table, built by `cloudsync` from what moto holds: moto is the lab's mock of the AWS API, and cloudsync turns the objects in it into Linux routes. A route propagated from a VPC and a static route are kernel routes (`ip route replace`), the static one written after, so it replaces the propagated one.

Routes learned from the VPN come from FRR's BGP, which installs them in the same VRF with a higher metric, so a kernel route for the same prefix wins: static, then VPC-propagated, then VPN-propagated, as AWS documents. That is an emulation by ordinary routing, not the transit gateway's own algorithm, and only the three sources of this lab are modeled.

## Part 1 — The VPN arrives with three prefixes

**Why.** A new connection brings routes you didn't write. Knowing which of them the hub will use, before you connect, is the difference between a quiet change and an outage.

Look at the starting point:

```bash on:ctl
cloud-show tgw
cloud-show routes tgw-rt
```

```bash on:hub
ip route show vrf tgw-rt
```

Every VPC's range is in `tgw-rt`, propagated from its attachment: `10.3.0.0/16 via 10.255.3.0 dev eth3` is `vpc-shared`'s. `onprem` announces three prefixes, as soon as its BGP sessions come up:

```bash on:onprem
vtysh -c "show running-config" | sed -n '/router bgp/,$p'
```

**Predict.** Once the VPN is up and propagates into `tgw-rt`, the hub has two routes for `10.3.0.0/16` (from `vpc-shared` and from the VPN) and one for `10.3.1.0/24` (from the VPN). Where does a packet from `prod1` to `10.3.1.10` go? And one to `10.3.200.5`?

**Task 1.** On `ctl`, write `/root/cloud/vpn.tf` with the data center's customer gateway (`198.51.100.10`, AS 65010, `Name` tag `dc`), a VPN connection on the transit gateway, and its attachment associated with `tgw-rt` and propagating to it. Apply it.

```bash on:ctl
cat > /root/cloud/vpn.tf <<'TF'
resource "aws_customer_gateway" "dc" {
  bgp_asn    = 65010
  ip_address = "198.51.100.10"
  type       = "ipsec.1"
  tags       = { Name = "dc" }
}

resource "aws_vpn_connection" "dc" {
  customer_gateway_id = aws_customer_gateway.dc.id
  transit_gateway_id  = aws_ec2_transit_gateway.tgw.id
  type                = "ipsec.1"
  tags                = { Name = "vpn-dc" }
}

resource "aws_ec2_transit_gateway_route_table_association" "vpn" {
  transit_gateway_attachment_id  = aws_vpn_connection.dc.transit_gateway_attachment_id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.main.id
}

resource "aws_ec2_transit_gateway_route_table_propagation" "vpn" {
  transit_gateway_attachment_id  = aws_vpn_connection.dc.transit_gateway_attachment_id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.main.id
}
TF
cd /root/cloud && tofu apply
```

Type `yes` at the plan of four resources. The customer gateway is the data center's router as the cloud knows it; `type = "ipsec.1"` is the customer gateway type for an IPsec VPN.

`onprem` already has both tunnels and their keys, so within a minute both BGP sessions come up. Then read the three prefixes on the hub (your message counts, times, `vrf-id` and `nhid` differ):

```bash on:hub
vtysh -c "show bgp vrf tgw-rt summary"
ip route show vrf tgw-rt 10.3.0.0/16
ip route show vrf tgw-rt 10.3.1.0/24
vtysh -c "show ip route vrf tgw-rt 10.3.1.10"
```

```text
IPv4 Unicast Summary:
BGP router identifier 169.254.10.1, local AS number 64512 VRF tgw-rt vrf-id 4
BGP table version 6
RIB entries 10, using 1280 bytes of memory
Peers 2, using 33 KiB of memory

Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
169.254.10.2    4      65010        23        26        6    0    0 00:03:10            3        6 N/A
169.254.10.6    4      65010        23        26        6    0    0 00:03:10            3        6 N/A

Total number of neighbors 2
10.3.0.0/16 via 10.255.3.0 dev eth3 onlink
10.3.1.0/24 nhid 90 proto bgp metric 20
	nexthop via 169.254.10.2 dev vpn0t1 weight 1
	nexthop via 169.254.10.6 dev vpn0t2 weight 1
Routing entry for 10.3.1.0/24
  Known via "bgp", distance 20, metric 0, vrf tgw-rt, best
  Last update 00:03:09 ago
  * 169.254.10.2, via vpn0t1, weight 1
  * 169.254.10.6, via vpn0t2, weight 1
```

```show
title: "prod1's ping to 10.3.1.10 leaves by the VPN, live"
text: "Live, after Task 1: press Live, then run the test \"Who answers on 10.3.1.10?\". The hub sends prod1's packets for 10.3.1.10 into the tunnels, so on the hub's outside link (eth5, toward the Internet) they show up as ESP, the encrypted IPsec packets, not as ICMP."
live:
  link: hub:eth5
  filter: ESP
  label: ESP
  color: "#e8590c"
  after: 1
```

### What happened

```show
title: "Three prefixes from the data center, two winners"
text: "Simulated: the VPN brings 10.3.0.0/16 and 10.3.1.0/24 into tgw-rt, where vpc-shared's 10.3.0.0/16 already is. Step through two packets from prod1."
simplifies: "Only the 10.3 routes are shown; both VPN tunnels are drawn as one link, and BGP's own timers are left out."
stage:
  nodes:
    prod: {at: [80, 180], kind: host, label: "prod1 10.1.1.10"}
    hub: {at: [400, 180], kind: router, label: "hub: tgw-rt"}
    shared: {at: [720, 60], kind: host, label: "vpc-shared 10.3.0.0/16"}
    dc: {at: [720, 300], kind: router, label: "data center (VPN)"}
  links: [prod-hub, hub-shared, hub-dc]
tables:
  "tgw-rt, the 10.3 routes":
    columns: [prefix, source, used]
    rows:
      - ["10.3.0.0/16", "propagated from vpc-shared", "yes"]
simulate:
  - caption: "The VPN comes up and propagates. The data center's 10.3.0.0/16 meets vpc-shared's: same prefix, so the source decides, and VPC-propagated ranks above VPN-propagated."
    send: [{from: dc, to: hub, label: "10.3.0.0/16, 10.3.1.0/24", color: "#1c7ed6"}]
    tables: {"tgw-rt, the 10.3 routes": {set: [["10.3.0.0/16", "propagated from the VPN", "no"], ["10.3.1.0/24", "propagated from the VPN", "yes"]]}}
  - caption: "prod1 sends to 10.3.200.5. Only the /16s contain it, and vpc-shared's wins."
    send: [{path: [prod, hub, shared], label: "to 10.3.200.5", color: "#e8590c"}]
  - caption: "prod1 sends to 10.3.1.10. The /24 is longer, so it wins before any source is compared: the packet goes to the data center's old server, though shared1 has that address too."
    send: [{path: [prod, hub, dc], label: "to 10.3.1.10", color: "#c92a2a"}]
```

The answer to the Predict: `10.3.200.5` goes to `vpc-shared`, because for the same `/16` a VPC-propagated route ranks above a VPN-propagated one. `10.3.1.10` goes to the data center: longest prefix match runs first, and a `/24` from the VPN beats a `/16` from a VPC. Try it from `prod1`:

```bash on:prod1
ping -c 2 -W 1 10.3.1.10
curl -s -m 3 http://10.3.1.10/ || echo "no web page"
```

The ping is answered, by the data center's old server; the web page doesn't come, because that server no longer runs it.

Half of the shared services subnet has vanished for every spoke, and nothing in the hub looks wrong: a route that is more specific than you expected is the usual cause. `vtysh -c "show ip route vrf tgw-rt 10.3.1.10"` names the winner and its source.

```quiz
question: "The data center stops announcing 10.3.1.0/24 but keeps 10.3.0.0/16. Where does prod1's packet to 10.3.1.10 go now?"
choices:
  - text: "To vpc-shared: both remaining routes are /16s, and VPC-propagated ranks above VPN-propagated"
    correct: true
    why: "With the /24 gone, the two routes for 10.3.1.10 have the same length, so the source order decides."
  - text: "To the data center, because its route arrived last"
    why: "The order is by source, not by age."
  - text: "Across both, with equal-cost multipath"
    why: "AWS doesn't use equal-cost multipath between different attachment types for one prefix."
```

## Part 2 — A static route for the moved subnet

**Why.** The data center can change its announcements only in its change window, on Saturday. The shared services must work today, so the cloud side must outrank the VPN's `/24` without waiting.

**How.** A route that outranks a propagated one for the same prefix: a static route. `aws_ec2_transit_gateway_route` puts one in a transit gateway route table, with an attachment as its target (Terraform AWS provider, *aws_ec2_transit_gateway_route*). Static routes rank first in AWS's order.

**Predict.** You add a static `10.3.1.0/24` to `vpc-shared`'s attachment. The VPN still announces its `10.3.1.0/24`. Which one does `tgw-rt` use, and would the `10.3.1.0/24` from the VPN still appear in AWS's console?

**Task 2.** On `ctl`, write `/root/cloud/routes.tf` with a static route in `tgw-rt` for `10.3.1.0/24` to `vpc-shared`'s attachment, and apply it.

```bash on:ctl
cat > /root/cloud/routes.tf <<'TF'
resource "aws_ec2_transit_gateway_route" "shared_moved" {
  destination_cidr_block         = "10.3.1.0/24"
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.vpc["shared"].id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.main.id
}
TF
cd /root/cloud && tofu apply
cloud-show routes tgw-rt
```

`vpc["shared"]` is the `shared` entry of the `for_each` in `transit.tf`. Then look on the hub and from `prod1`:

```bash on:hub
ip route show vrf tgw-rt 10.3.1.0/24
grep "10.3.1.0/24" /var/log/cloudsync.log | tail -2
```

```bash on:prod1
curl -s -m 3 http://10.3.1.10/
```

### What happened

```show
title: "A static route outranks the VPN's /24"
text: "Simulated: the same /24 from two sources. The static route wins; the VPN's waits behind it."
simplifies: "Only 10.3.1.0/24 is shown; the API call and cloudsync's pass are one step."
stage:
  nodes:
    ctl: {at: [80, 60], icon: "⌨", label: "ctl: tofu apply"}
    prod: {at: [80, 260], kind: host, label: "prod1"}
    hub: {at: [400, 260], kind: router, label: "hub: tgw-rt"}
    shared: {at: [720, 140], kind: host, label: "shared1 10.3.1.10"}
    dc: {at: [720, 380], kind: router, label: "data center (VPN)"}
  links: [ctl-hub, prod-hub, hub-shared, hub-dc]
tables:
  "tgw-rt, 10.3.1.0/24":
    columns: [source, rank, used]
    rows:
      - ["propagated from the VPN", "VPN-propagated", "yes"]
simulate:
  - caption: "You apply the static route. cloudsync writes it into the hub's VRF as a kernel route, which outranks the BGP route for the same prefix."
    send: [{from: ctl, to: hub, label: "CreateTransitGatewayRoute 10.3.1.0/24", color: "#1c7ed6"}]
    tables: {"tgw-rt, 10.3.1.0/24": {set: [["static, to vpc-shared", "static", "yes"], ["propagated from the VPN", "VPN-propagated", "no"]]}}
  - caption: "prod1's packet to 10.3.1.10 now reaches shared1. The data center still announces the /24; AWS would not even list it while the static route exists."
    send: [{path: [prod, hub, shared], label: "to 10.3.1.10", color: "#2b8a3e"}]
```

The answer to the Predict: the static route. On AWS, the propagated `/24` would not be listed in the route table while the static route for the same prefix exists (AWS, *How AWS Transit Gateway works*). On `hub` you can still see both, because FRR keeps the BGP route as a candidate: `vtysh -c "show ip route vrf tgw-rt 10.3.1.0/24"` lists it without the selected mark. That is one place where the lab shows more than AWS's console would.

```quiz
question: "Six months later, someone deletes routes.tf in a cleanup, and the data center never changed its announcements. What happens to 10.3.1.10?"
choices:
  - text: "Traffic goes back to the data center: the VPN's /24 is longer than vpc-shared's /16 again"
    correct: true
    why: "The static route was the only thing outranking the VPN's /24. Without it, longest prefix match picks the /24 again."
  - text: "Nothing: vpc-shared now owns 10.3.1.0/24"
    why: "A VPC propagates its CIDR blocks, here 10.3.0.0/16, not its subnets."
  - text: "The hub drops it: a deleted static route leaves a blackhole"
    why: "Deleting a static route removes it; a blackhole is a route you add on purpose."
```

## Part 3 — The change window: clean up at the source

**Why.** A static route that papers over a wrong announcement is a trap for whoever comes next (Part 2's quiz). The fix belongs where the mistake is: the data center stops announcing ranges it no longer has, and then the static route can go.

**Predict.** After the data center withdraws both `10.3` prefixes and you delete the static route, which route carries `prod1`'s packets to `10.3.1.10`, and what is its source?

**Task 3.** On `onprem`, retire the old server's address and remove the two `network` statements and the blackhole route that originated the summary. Then, on `ctl`, delete `routes.tf` and apply.

```bash on:onprem
ip addr del 10.3.1.10/24 dev lan0
vtysh -c 'configure terminal' -c 'router bgp 65010' -c 'address-family ipv4 unicast' \
  -c 'no network 10.3.0.0/16' -c 'no network 10.3.1.0/24' -c 'exit-address-family' -c 'exit' \
  -c 'no ip route 10.3.0.0/16 blackhole'
```

`network` makes BGP announce a prefix that is in the router's own table; `10.3.0.0/16` was there only because of the blackhole route, the usual way to originate a summary (FRRouting, *BGP*, "network").

```bash on:ctl
rm /root/cloud/routes.tf
cd /root/cloud && tofu apply
```

OpenTofu plans one resource to destroy. Then check what the data center still sends, and the route the hub uses:

```bash on:hub
vtysh -c "show bgp vrf tgw-rt neighbors 169.254.10.2 routes"
vtysh -c "show ip route vrf tgw-rt 10.3.1.10"
```

### What happened

```show
title: "Cleaned up: one source per prefix"
text: "Simulated: the data center withdraws its two leftovers, then the static route goes. vpc-shared's own range carries the subnet."
simplifies: "The withdrawals and the deletion are one step each; BGP sends them in update messages within seconds."
stage:
  nodes:
    prod: {at: [80, 180], kind: host, label: "prod1"}
    hub: {at: [400, 180], kind: router, label: "hub: tgw-rt"}
    shared: {at: [720, 60], kind: host, label: "shared1 10.3.1.10"}
    dc: {at: [720, 300], kind: router, label: "data center (VPN)"}
  links: [prod-hub, hub-shared, hub-dc]
tables:
  "tgw-rt, the 10.3 routes":
    columns: [prefix, source, used]
    rows:
      - ["10.3.1.0/24", "static, to vpc-shared", "yes"]
      - ["10.3.0.0/16", "propagated from vpc-shared", "yes"]
simulate:
  - caption: "The data center withdraws 10.3.0.0/16 and 10.3.1.0/24. Only 192.168.10.0/24 comes over the VPN now."
    send: [{from: dc, to: hub, label: "withdraw 10.3.0.0/16, 10.3.1.0/24", color: "#1c7ed6"}]
  - caption: "You delete the static route. Nothing more specific than vpc-shared's /16 is left."
    tables: {"tgw-rt, the 10.3 routes": {del: ["10.3.1.0/24"]}}
  - caption: "prod1's packet to 10.3.1.10 matches the propagated /16 and reaches shared1."
    send: [{path: [prod, hub, shared], label: "to 10.3.1.10", color: "#2b8a3e"}]
```

The answer to the Predict: `10.3.0.0/16`, propagated from `vpc-shared`'s attachment, the only route left that contains `10.3.1.10`. The table now has one source per prefix, and the next change to it can't be surprised by a forgotten announcement.

```quiz
question: "Why remove the data center's 10.3.0.0/16 too, when vpc-shared's propagated /16 already outranks it?"
choices:
  - text: "Because it is a backup that would take over silently if vpc-shared's attachment stopped propagating"
    correct: true
    why: "A losing route waits in the table's candidates. If the preferred one goes, the hub uses the next one, here a data center that has no such servers."
  - text: "Because two routes for one prefix break the transit gateway"
    why: "Several routes for one prefix are normal; the order picks one."
  - text: "Because the VPN can carry only one prefix"
    why: "A VPN attachment with BGP carries many prefixes."
```

<details class="deeper"><summary>Going deeper: a Direct Connect gateway as a fourth source, and why the lab can't show it</summary>

AWS's order puts Direct Connect gateway-propagated routes at rank 5, above every VPN-propagated route (rank 8), and says a table shows only the preferred one: with the same prefix over a Direct Connect gateway and a VPN, "you see only the Direct Connect route" until it is no longer advertised (AWS, *How AWS Transit Gateway works*, "Route evaluation order"). That is the usual hybrid design: the circuit carries the traffic, the VPN waits invisibly behind it.

This lab can't build rank 5: the lab's cloud (moto and cloudsync) builds no Direct Connect gateway, so the hub never holds a Direct Connect route. The next module, `cloud-hybrid`, builds a private circuit with a VPN as its backup. Rank 3 (prefix list references) is missing for the same reason: the lab's API doesn't have it, which is why `cloud-transit-hub-segmentation` Part 3 writes one blackhole route per prefix list entry instead.

</details>

## Three clouds compared

| | AWS (this lab) | Azure | Google Cloud |
|---|---|---|---|
| Where the order applies | a transit gateway route table | a subnet's effective routes (hub-and-spoke), or a Virtual WAN (wide area network) hub's route table | a VPC network's routes |
| Longest prefix first | yes | yes | yes, after special paths, policy-based routes and subnet routes |
| Same prefix, different sources | static, then VPC-propagated, then Direct Connect gateway, then VPN-propagated (and more) | user-defined route, then BGP route, then system route | custom route type and priority decide |
| A route that hides a more specific one | none: longest prefix always first on a transit gateway | system routes for the VNet's own range and peerings win even over a more specific BGP route | a subnet route ends the search |
| What this lab builds | VRFs on `hub`, kernel routes for static and VPC-propagated, BGP for the VPN | | |

Sources: AWS, *How AWS Transit Gateway works*; Microsoft Learn, *Virtual network traffic routing*; Google Cloud, *Routes*, "Routing order". `cloud-transit-reading-route-order` compares them in detail.

## Summary

- A transit gateway route table takes the most specific route first; only routes with the same prefix are compared by source.
- You connected the data center by VPN and saw its /24 take traffic away from the shared VPC, although nothing in that VPC had changed.
- For the shared /16, the VPC-propagated route won over the VPN-propagated one, as AWS's order says.
- You added a static route for the moved subnet, and it outranked the VPN's route for the same prefix.
- On AWS a propagated route is not listed while a static route for the same prefix exists; the lab's hub still shows both.
- A static route that covers a wrong announcement is a stopgap, so you withdrew the old prefixes at the data center and then deleted the static route.
- The lab gets AWS's order from ordinary Linux and FRR routing, for the three sources it models, and not from the transit gateway's own algorithm.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Longest prefix match | the most specific route that contains the destination is used first | Concepts for this lab |
| Static route | a route you add to a table yourself; it ranks first among routes for one prefix | Part 2 |
| VPC-propagated route | a VPC's own range, put into the table by its attachment | Part 1 |
| VPN-propagated route | a prefix the data center announces over the VPN with BGP | Part 1 |
| Customer gateway | the data center's router as the cloud knows it | Part 1 |
| Preferred route | the one route per prefix that the transit gateway's table shows | Concepts for this lab |
| Summary (aggregate) | one shorter prefix that covers several more specific ones | Concepts for this lab |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check cloud-transit-hub-route-evaluation
```

## Security lens

- **A more specific route is a hijack, accidental or not.** The data center's `/24` took traffic away from a VPC without anyone touching the VPC. Accept only the prefixes a peer should send: a prefix list on the customer side's announcements, and on AWS's side the fact that a VPN propagation brings whatever the peer advertises, so review what a new connection announces before you propagate it (`show bgp vrf tgw-rt neighbors 169.254.10.2 routes`).
- **An old server that still answers is a trap.** `10.3.1.10` answered pings from the data center for weeks after the move. Retire addresses with the service, or a client can send data to a machine nobody maintains.
- **Static routes outlive their reason.** Record why each static route exists (a tag or a comment in the code) and remove it with the change that made it unnecessary.

## Further consideration

1. The data center could have announced `10.3.1.0/24` with a longer AS path instead of withdrawing it. Would that have changed anything on the transit gateway in Part 1? (AS path compares routes of the same source only.)
2. A Direct Connect gateway and the VPN both announce `192.168.10.0/24`. Which one does `tgw-rt` use, and what happens if someone adds a static `192.168.10.0/24` to the VPN attachment during a migration?

## Reference

- AWS, [*How AWS Transit Gateway works*](https://docs.aws.amazon.com/vpc/latest/tgw/how-transit-gateways-work.html), "Route evaluation order": longest prefix first; for the same prefix, static, then VPC-propagated, Direct Connect gateway-propagated, VPN-propagated and the rest; a static route hides a propagated route for the same destination; only the preferred route is shown.
- AWS, [*Transit gateway route tables*](https://docs.aws.amazon.com/vpc/latest/tgw/tgw-route-tables.html): association, propagation and static routes.
- Terraform AWS provider: [*aws_customer_gateway*](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/customer_gateway), [*aws_vpn_connection*](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/vpn_connection), [*aws_ec2_transit_gateway_route*](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/ec2_transit_gateway_route).
- Microsoft Learn, [*Virtual network traffic routing*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-networks-udr-overview), "How Azure selects routes".
- Google Cloud, [*Routes*](https://docs.cloud.google.com/vpc/docs/routes), "Routing order".
- FRRouting, [*BGP*](https://docs.frrouting.org/en/latest/bgp.html): `network`, route selection, `show bgp neighbors ... routes`.
- RFC 4632, [*Classless Inter-domain Routing (CIDR)*](https://www.rfc-editor.org/rfc/rfc4632.html), V. Fuller, T. Li, August 2006, §4.1: punching a hole in an aggregate, the longer match preferred, renumbering eventually (Introduction)
- AWS whitepaper *Building a Scalable and Secure Multi-VPC AWS Network Infrastructure*, [*AWS Transit Gateway*](https://docs.aws.amazon.com/whitepapers/latest/building-scalable-secure-multi-vpc-network-infrastructure/transit-gateway.html): all hybrid connectivity, VPN and Direct Connect, on a single gateway (Introduction)
