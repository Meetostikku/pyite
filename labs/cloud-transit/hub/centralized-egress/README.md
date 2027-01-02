# Central egress: every spoke out through one NAT gateway

## Introduction

**What central egress is.** A transit hub joins many networks (`cloud-transit-primer` tells its story). Each
of them also needs a way out to the Internet, and for private addresses that way out is Network Address
Translation (NAT): a device that rewrites a packet's private source Internet Protocol (IP) address to a public one on the way
out, and back on the way in. **Central egress** builds that way out once, in one network, and sends every
other network's Internet traffic there through the hub. On Amazon Web Services (AWS), those networks are
Virtual Private Clouds (VPCs).

**Where NAT came from.** Network Address Translation (NAT) was first written down in Request for Comments (RFC) 1631, in
May 1994, as short-term relief for address depletion ([RFC 1631](https://www.rfc-editor.org/rfc/rfc1631.html)); that story, and that
of its successor, RFC 3022, is told in the Introduction of `cloud-design-zones-overlapping-ranges`, in the Cloud design module.

**Centralizing it.** A NAT gateway in every spoke VPC costs an hourly charge each. AWS's multi-VPC whitepaper describes the alternative you build here: one egress VPC with the NAT gateways, and every spoke's Internet traffic sent there through the transit gateway. It notes the cost on the other side, an extra transit gateway data processing charge for that traffic (AWS whitepaper, *Using the NAT gateway for centralized IPv4 egress*). This lab measures no prices: it only builds the path.

**Where this lab fits.** This is the fifth lab of the series `cloud-transit-hub`, back on the AWS hub after the two Azure labs. It finishes the default route and the blackhole that
`cloud-transit-hub-segmentation` put in the spokes' table. Next, `cloud-transit-hub-inter-region-peering`
adds a second Region.

## Before you start

- `cloud-transit-hub-segmentation`: `rt-spokes`, its default route to `vpc-egress`'s attachment and its blackhole, which this lab builds on.
- `cloud-transit-primer`: association and propagation, and the hub's route tables as Virtual Routing and Forwarding (VRF) tables.
- From the cloud foundations: a VPC's subnets, a route table per subnet, and the internet gateway.

## Scenario

Pellmoor Freight's prod and dev Virtual Private Clouds (VPCs) are kept apart on the transit gateway, and both reach shared services and the data center. The last Amazon Web Services (AWS) lab, `cloud-transit-hub-segmentation`, already gave the spokes' table `rt-spokes` a default route to the egress VPC, `vpc-egress`, and a blackhole for `10.0.0.0/8`. But nothing in `vpc-egress` leads out yet, and the spokes' own subnets don't send Internet traffic to the hub. In this lab you build the way out once, for every spoke: a Network Address Translation (NAT) gateway in `vpc-egress`. Then `prod1` and `dev1` fetch a page from the Internet, and you check what the Internet sees.

| Node | Role | Addresses |
|---|---|---|
| `ctl` | you: OpenTofu, `cloud-show` | `10.250.0.10` |
| `prod1`, `dev1` | virtual machines (VMs) in `vpc-prod` and `vpc-dev` | `10.1.1.10`, `10.2.1.10` |
| `hub` | the transit gateway `tgw`: route tables `rt-spokes` (prod, dev) and `tgw-rt` (shared, egress, the virtual private network, VPN) | attachment links `10.255.1.1` to `10.255.4.1` |
| `r-egress` | `vpc-egress`'s router (`10.4.0.0/16`): subnet `egress-tgw` `10.4.0.0/28` holds the attachment, `egress-public` `10.4.1.0/24` the NAT gateway | attachment `10.255.4.0` (`eth2`) |
| `natgw` | the NAT gateway's node, idle until you create the NAT gateway | `10.4.1.20` (`eth1`), placed by the lab's map |
| `igw` | the internet gateway's node: one-to-one NAT of each elastic Internet Protocol (IP) address | `10.4.255.1` toward `r-egress`, `192.0.2.1` toward the Internet |
| `inet` | the Internet, with a web server that answers "hello from inet" | `203.0.113.80` |

## Concepts for this lab

**A public NAT gateway is two translations.** AWS offers two kinds of NAT gateway. A *public* one, the default, lets instances in private subnets connect to the Internet, "but the instances can't receive unsolicited inbound connections". It goes in a public subnet, needs an elastic IP address at creation, and its subnet routes to the VPC's internet gateway.

The translation happens twice: the NAT gateway maps each instance's source address to its own private address, and "the internet gateway then maps the private IPv4 address of the public NAT gateway to the Elastic IP address" (AWS, *NAT gateways*). In this lab that is `natgw` and `igw`. A *private* NAT gateway has no elastic IP address and is for reaching other networks, not the Internet.

**Many hosts, one address.** Address translation was written up as a stopgap for a shortage of addresses (the Introduction has
the history). Request for Comments (RFC) 3022 describes Network Address Port Translation (NAPT): many private addresses and their
ports mapped to a single address and its ports, the many-to-one sharing you see in Part 3 when every spoke
leaves as one elastic IP address. It also states the property AWS's page gives in its own words: "In a
traditional NAT, sessions are uni-directional, outbound from the private network"
([RFC 3022 §2](https://www.rfc-editor.org/rfc/rfc3022.html#section-2)). So "no unsolicited inbound connections"
is the traditional NAT design, not an extra feature added on top.

**Four route tables, in order.** A request from `prod1` to `203.0.113.80` is looked up four times:

| Where | Table | Route used | Who wrote it |
|---|---|---|---|
| `vpc-prod`'s router | `rt-prod` | `0.0.0.0/0` to the transit gateway | you, Task 2 |
| `hub` | `rt-spokes` | `0.0.0.0/0` to `vpc-egress`'s attachment | segmentation lab |
| `r-egress`, arriving from the attachment | `rt-egress-tgw` | `0.0.0.0/0` to the NAT gateway | you, Task 1 |
| `r-egress`, arriving from the NAT gateway | `rt-egress-pub` | `0.0.0.0/0` to the internet gateway | you, Task 1 |

The third line is the one people forget exists. The transit gateway's elastic network interfaces (ENIs) sit in the attachment subnet, `egress-tgw`, and in AWS's words, once traffic is in the egress VPC it "follows the routes defined in the subnet route table where these Transit Gateway ENIs are present", so that subnet's table decides.

The reply needs one more route: the whitepaper says to add "a static route table entry in the NAT gateway subnet route table pointing all spoke VPC bound traffic to Transit Gateway". Here that is `10.0.0.0/8` in `rt-egress-pub`.

## Part 1 — The way out of vpc-egress

**Why.** The hub already sends the spokes' default route to `vpc-egress`, where it arrives with nowhere to go. Build the exit first, then the entrance.

```show
title: What vpc-egress does with a packet from the hub
text: Step through one request from prod1 once Task 1 is in place, and the two route tables in vpc-egress that handle it.
simplifies: vpc-prod's router and the hub are drawn as one hop each; the elastic IP address is drawn as "EIP", and only the routes this request uses are in the tables.
stage:
  nodes:
    prod1: {at: [40, 140], kind: host}
    hub: {at: [230, 140], label: transit gateway}
    r-egress: {at: [440, 140], label: vpc-egress router}
    natgw: {at: [440, 30], label: NAT gateway}
    igw: {at: [670, 140], label: internet gateway}
    inet: {at: [880, 140], kind: cloud, label: the Internet}
  links: [prod1-hub, {hub-r-egress: attachment}, r-egress-natgw, r-egress-igw, igw-inet]
tables:
  "r-egress":
    columns: [arrives from, table, route used]
    rows: [["hub (egress-tgw)", rt-egress-tgw, "0/0 to natgw"], ["natgw (egress-public)", rt-egress-pub, "0/0 to igw"]]
simulate:
  - caption: "prod1's request to 203.0.113.80 reaches vpc-egress from the hub. It arrived on the attachment, in subnet egress-tgw, so rt-egress-tgw decides: the NAT gateway."
    send: [{path: [prod1, hub, r-egress, natgw], label: "10.1.1.10 → inet", color: "#e8590c"}]
  - caption: "natgw rewrites the source to its own address, 10.4.1.20, and hands the packet back. It arrived from the NAT gateway's subnet, so rt-egress-pub decides: the internet gateway."
    send: [{path: [natgw, r-egress, igw], label: "10.4.1.20 → inet", color: "#e8590c"}]
  - caption: "igw rewrites 10.4.1.20 to the elastic IP address, the only address the Internet sees."
    send: [{path: [igw, inet], label: "EIP → inet", color: "#e8590c"}]
  - caption: "The reply goes back the same way, each translation undone in reverse. From natgw to prod1 it is looked up in rt-egress-pub again: 10.0.0.0/8 to the transit gateway."
    send: [{path: [inet, igw, r-egress, natgw, r-egress, hub, prod1], label: reply, color: "#c2255c"}]
```

**Predict.** Task 1 puts `10.0.0.0/8` in `rt-egress-pub`, the NAT gateway's subnet. What would happen to the reply if it weren't there: would `prod1` see an error, or nothing at all?

**Task 1.** On `ctl`, write `/root/cloud/egress.tf` with an internet gateway for `vpc-egress` (`Name` tag `igw-egress`), an elastic IP address, a public NAT gateway in `egress-public` (`Name` tag `natgw-egress`), and the two route tables with their associations. The `Name` tags of the gateways are how the lab's map finds the nodes that play them. Then apply it.

```bash on:ctl
cat > /root/cloud/egress.tf <<'TF'
resource "aws_internet_gateway" "egress" {
  vpc_id = aws_vpc.egress.id
  tags   = { Name = "igw-egress" }
}

resource "aws_eip" "natgw" {
  domain = "vpc"
  tags   = { Name = "eip-natgw-egress" }
}

resource "aws_nat_gateway" "egress" {
  connectivity_type = "public"
  allocation_id     = aws_eip.natgw.id
  subnet_id         = aws_subnet.egress_public.id
  tags              = { Name = "natgw-egress" }
  depends_on        = [aws_internet_gateway.egress]
}

resource "aws_route_table" "egress_tgw" {
  vpc_id = aws_vpc.egress.id
  tags   = { Name = "rt-egress-tgw" }
  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.egress.id
  }
}

resource "aws_route_table_association" "egress_tgw" {
  subnet_id      = aws_subnet.egress_tgw.id
  route_table_id = aws_route_table.egress_tgw.id
}

resource "aws_route_table" "egress_public" {
  vpc_id = aws_vpc.egress.id
  tags   = { Name = "rt-egress-pub" }
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.egress.id
  }
  route {
    cidr_block         = "10.0.0.0/8"
    transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  }
}

resource "aws_route_table_association" "egress_public" {
  subnet_id      = aws_subnet.egress_public.id
  route_table_id = aws_route_table.egress_public.id
}

output "egress_public_ip" {
  value = aws_eip.natgw.public_ip
}
TF
cd /root/cloud && tofu apply
```

Type `yes` at the plan. `depends_on` makes OpenTofu create the internet gateway first; the provider's own example for a public NAT gateway recommends "an explicit dependency on the Internet Gateway for the VPC". Then run **vpc-egress's route tables and rules (r-egress)** in **Tests**:

```text
0:	from all lookup local
10:	from all to 10.4.0.0/16 lookup main
101:	from all iif eth1 lookup rt-egress-pub
102:	from all iif eth2 lookup rt-egress-tgw
901:	from all iif eth1 blackhole
902:	from all iif eth2 blackhole
32766:	from all lookup main
32767:	from all lookup default
== rt-egress-tgw
default via 10.4.1.20 dev eth1 onlink
== rt-egress-pub
default via 10.4.255.1 dev eth4
10.0.0.0/8 via 10.255.4.1 dev eth2
```

### What happened

Each port of `r-egress` looks up the table of the subnet behind it: `eth1` is the NAT gateway's port in `egress-public`, `eth2` the transit gateway attachment in `egress-tgw`. That is the cloud's rule written as Linux policy routing. Rule 10 comes first, so anything for `vpc-egress`'s own range (the NAT gateway's address, for the replies) always takes the VPC's local route, and rules 901 and 902 drop what a subnet's table doesn't route.

The Predict: without `10.0.0.0/8` in `rt-egress-pub`, the NAT gateway's reply toward `10.1.1.10` would match only `0.0.0.0/0` and leave by the internet gateway, which drops it: `10.1.1.10` has no elastic IP address. `prod1` would see nothing at all, only a timeout, and every table would look right except the one you didn't think of.

```quiz
question: "A packet for 203.0.113.80 reaches r-egress from the hub, on the attachment's port. Which route table decides where it goes next?"
choices:
  - text: "rt-egress-tgw, the table of the attachment's subnet egress-tgw"
    correct: true
    why: "Traffic from the transit gateway follows the route table of the subnet its network interfaces sit in."
  - text: "rt-egress-pub, because the packet is going to the Internet"
    why: "The destination doesn't pick the table; where the packet entered the VPC does. rt-egress-pub decides only after the NAT gateway."
  - text: "The VPC's main route table, as for everything that isn't from a VM"
    why: "Only a subnet with no explicit association uses the main table; egress-tgw has one."
```

## Part 2 — Every spoke's default route

**Why.** `rt-spokes` on the hub has the default route, but a spoke's own subnet decides first whether a packet even goes to the hub. `rt-prod` and `rt-dev` only send `10.0.0.0/8` and `192.168.0.0/16` there.

```show
title: Two spokes, one exit, and still no path between them
text: Step through prod1 and dev1 reaching the Internet, and prod1 trying dev1.
simplifies: The VPC routers, vpc-egress's two subnets and the internet gateway are left out; the hub's table is cut to the three routes that decide.
stage:
  nodes:
    prod1: {at: [40, 60], kind: host}
    dev1: {at: [40, 220], kind: host}
    hub: {at: [300, 140], label: rt-spokes}
    natgw: {at: [580, 140], label: NAT gateway}
    inet: {at: [860, 140], kind: cloud, label: the Internet}
  links: [prod1-hub, dev1-hub, {hub-natgw: vpc-egress}, natgw-inet]
tables:
  "hub, rt-spokes":
    columns: [destination, target]
    rows: [["10.3.0.0/16", vpc-shared], ["10.0.0.0/8", blackhole], ["0.0.0.0/0", vpc-egress]]
simulate:
  - caption: "After Task 2, prod1's subnet sends 0.0.0.0/0 to the hub. rt-spokes has no more specific route for 203.0.113.80, so the default wins: vpc-egress."
    send: [{path: [prod1, hub, natgw, inet], label: "to 203.0.113.80", color: "#e8590c"}]
  - caption: "dev1 goes the same way, out through the same NAT gateway and the same elastic IP address."
    send: [{path: [dev1, hub, natgw, inet], label: "to 203.0.113.80", color: "#1971c2"}]
  - caption: "prod1 to dev1: 10.2.1.10 matches 10.0.0.0/8 before 0.0.0.0/0. The blackhole drops it at the hub."
    send: [{path: [prod1, hub], label: "to 10.2.1.10", color: "#e8590c"}]
    ports: {hub:prod1: {text: blackhole, tone: bad}}
```

**Predict.** After Task 2, `rt-prod` has two routes to the transit gateway that cover `10.2.1.10`: `10.0.0.0/8` and `0.0.0.0/0`. Does that change anything for prod-to-dev traffic?

**Task 2.** Give `rt-prod` and `rt-dev`, and only those, a `0.0.0.0/0` route to the transit gateway. Edit `aws_route_table.spoke` in `/root/cloud/network.tf`: add a `dynamic "route"` block after its `tags` line, then apply.

```bash on:ctl
nano /root/cloud/network.tf
```

```text
  tags     = { Name = "rt-${each.key}" }
  dynamic "route" {
    for_each = contains(["prod", "dev"], each.key) ? ["0.0.0.0/0"] : []
    content {
      cidr_block         = route.value
      transit_gateway_id = aws_ec2_transit_gateway.tgw.id
    }
  }
```

```bash on:ctl
cd /root/cloud && tofu apply
```

Why not a separate `aws_route` resource? The table already has inline `route` blocks, and the provider says you "cannot use a aws_route_table inline route blocks in conjunction with any aws_route resources": each apply would overwrite the other's routes. Pick one style per table.

Then run **prod1 fetches inet's page** and **prod1 traces to inet** in **Tests** (your times differ):

```text
hello from inet
HTTP 200 in 0.006665 s
traceroute to 203.0.113.80 (203.0.113.80), 30 hops max, 60 byte packets
 1  10.1.1.1  0.077 ms
 2  *
 3  *
 4  10.4.1.20  0.085 ms
 5  *
 6  10.4.255.1  0.093 ms
 7  203.0.113.80  0.116 ms
```

### What happened

The trace has seven hops: `vpc-prod`'s router, the hub, `vpc-egress`'s router, the NAT gateway, `vpc-egress`'s router again (now as the public subnet's `.1`), the internet gateway, the server. Hops 2, 3 and 5 show `*`: the hub, and `vpc-egress`'s router both times, stay silent in this lab. A hop shown as `*` is a router whose own error message has no way back to `10.1.1.10`; the hub, for one, answers from `rt-spokes`, which holds no route to prod's range, just as the transit gateway would send shared's reply by `tgw-rt`, not by `rt-spokes`.

The NAT gateway hands every packet back to the router it came from, the same port, in and out: it is "one-armed" in its subnet.

The Predict: no change. `10.0.0.0/8` is more specific than `0.0.0.0/0`, so the subnet still sends `10.2.1.10` to the hub by the same route, and the hub's `10.0.0.0/8` blackhole in `rt-spokes` still drops it. Segmentation lives on the hub; the subnet only decides that the hub gets the packet.

```quiz
question: "shared1's subnet table, rt-shared, has no default route, and vpc-shared is associated with tgw-rt, which has none either. What happens when shared1 fetches http://203.0.113.80/?"
choices:
  - text: "rt-shared has no route for it, so the packet never leaves vpc-shared"
    correct: true
    why: "A subnet's table decides first. Central egress for shared needs both its subnet's default route and one in tgw-rt."
  - text: "It goes out through the NAT gateway like prod and dev"
    why: "Only prod's and dev's subnets got the default route, and only rt-spokes has one on the hub."
  - text: "It reaches the Internet with its own address"
    why: "vpc-shared has no internet gateway, and 10.3.1.10 has no elastic IP address."
```

## Part 3 — What the Internet sees, and why the blackhole matters

**Why.** Partners allow-list addresses, logs on the far side record them, and you need to know which one your spokes use. And a NAT gateway in the middle of the hub's paths can do more than you asked.

```show
title: Without the blackhole, the NAT gateway joins prod to dev
text: Step through prod1 pinging dev1 in a rt-spokes that had only its default route. The lab never builds this; it is the Predict below.
simplifies: The VPC routers and vpc-egress's subnet tables are drawn as the hops they lead to; the internet gateway is left out because this traffic never reaches it.
stage:
  nodes:
    prod1: {at: [40, 60], kind: host}
    dev1: {at: [40, 220], kind: host}
    hub: {at: [330, 140], label: transit gateway}
    natgw: {at: [700, 140], label: NAT gateway}
  links: [prod1-hub, dev1-hub, {hub-natgw: vpc-egress}]
tables:
  "hub":
    columns: [table, 10.2.1.10 matches]
    rows: [["rt-spokes, no blackhole", "0/0 to vpc-egress"], ["tgw-rt", "10.2.0.0/16 to vpc-dev"]]
simulate:
  - caption: "rt-spokes has no route for 10.2.0.0/16; with no blackhole, 0.0.0.0/0 sends the ping to vpc-egress."
    send: [{path: [prod1, hub, natgw], label: "10.1.1.10 → 10.2.1.10", color: "#e8590c"}]
  - caption: "rt-egress-tgw sends everything to the NAT gateway. It rewrites the source to 10.4.1.20, and rt-egress-pub's 10.0.0.0/8 sends it back to the hub, where vpc-egress is associated with tgw-rt."
    send: [{path: [natgw, hub, dev1], label: "10.4.1.20 → 10.2.1.10", color: "#e8590c"}]
  - caption: "dev1 answers 10.4.1.20, and the NAT gateway hands the answer to prod1. Prod reaches dev, and dev's logs show only the NAT gateway's address."
    send: [{path: [dev1, hub, natgw, hub, prod1], label: reply, color: "#c2255c"}]
    ports: {hub:dev1: {text: segmentation broken, tone: bad}}
```

**Predict.** If the segmentation lab had stopped before its blackhole, would `prod1` reach `dev1` now? Trace it through the four tables in Concepts before you read on.

**Task 3.** In **Tests**, start **inet watches who fetches its page (20 s)**, and while it runs, run **prod1 fetches inet's page**. Compare the source address `inet` printed with the elastic IP address OpenTofu knows, and write the address `inet` saw into `/root/answers/egress-source` on `ctl`.

```show
title: "What leaves for the Internet, live"
text: "Live, after Task 2: press Live, then run the test \"prod1 fetches inet's page\". The SYN that opens the connection crosses the internet gateway's outside link (igw's eth2) with the elastic IP address as its source: prod1's 10.1.1.10 and the NAT gateway's 10.4.1.20 stay inside vpc-egress."
live:
  link: igw:eth2
  filter: HTTP
  match: SYN
  label: SYN
  color: "#e8590c"
  after: 2
```

What `inet` printed (your time and source port differ):

```text
tcpdump: verbose output suppressed, use -v[v]... for full protocol decode
listening on eth1, link-type EN10MB (Ethernet), snapshot length 262144 bytes
02:25:58.852603 IP 198.51.100.128.54142 > 203.0.113.80.80: tcp 0

1 packet captured
1 packet received by filter
0 packets dropped by kernel
```

```bash on:ctl
cd /root/cloud && tofu output egress_public_ip
mkdir -p /root/answers
echo <the source address inet saw> > /root/answers/egress-source
```

```text
"198.51.100.128"
```

### What happened

The address is `198.51.100.128`: this lab's cloud hands out elastic IP addresses in order from `198.51.100.128/25`, a documentation range, and this is its first (on AWS the address comes from Amazon's pool). It is the one `tofu output` shows, and the one **The NAT gateway's translations (natgw)** and **The internet gateway's elastic IP addresses (igw)** show on the two translating nodes. Neither `10.1.1.10` nor `10.4.1.20` ever reaches the Internet.

The Predict: yes, and that is the shortcut the show card draws. Without the blackhole, `0.0.0.0/0` in `rt-spokes` carries `dev1`'s address to `vpc-egress`, the NAT gateway rewrites the source and sends it back through `tgw-rt`, which knows every VPC.

The design in AWS's whitepaper has the same `10.0.0.0/8` blackhole "to disallow the two VPCs from communicating with each other", and removing it is how that design would allow inter-VPC traffic. A default route to a NAT gateway is a route to everywhere the NAT gateway's own subnet can reach.

```quiz
question: "A partner will accept Pellmoor's requests only from addresses on its allow list. Which address does Pellmoor give it for prod1 and dev1?"
choices:
  - text: "The NAT gateway's elastic IP address"
    correct: true
    why: "The internet gateway maps the NAT gateway's private address to the elastic IP address; that is the only source the Internet sees."
  - text: "10.4.1.20, the NAT gateway's own address"
    why: "That is the source between the NAT gateway and the internet gateway, inside vpc-egress; it never reaches the Internet."
  - text: "10.1.1.10 and 10.2.1.10"
    why: "The NAT gateway replaces them before the packet leaves vpc-egress."
```

<details class="deeper"><summary>Going deeper: one NAT gateway per Availability Zone</summary>

This lab's `vpc-egress` has one NAT gateway, in one Availability Zone (AZ). AWS: "Each NAT gateway is created in a specific Availability Zone and implemented with redundancy in that zone", and "if the NAT gateway's Availability Zone is down, resources in the other Availability Zones lose internet access". Its advice is to "create a NAT gateway in each Availability Zone, and configure your routing to ensure that resources use the NAT gateway in the same Availability Zone" (AWS, *NAT gateway basics*).

In a central egress VPC that means one NAT gateway and one public subnet per AZ, and one attachment subnet per AZ with its own route table: `rt-egress-tgw` in AZ a sends `0.0.0.0/0` to the NAT gateway in AZ a, and so on. Give the egress VPC's attachment a subnet in every zone the spokes use: for traffic from a zone where the destination attachment has none, AWS says the transit gateway "will internally route that traffic to a random Availability Zone where the attachment is present" (AWS, *How AWS Transit Gateway works*; the primer's Part 6). With a subnet, a NAT gateway and a route table per zone, an outage in one zone takes only that zone's NAT gateway with it, as long as the rest of the path stays in the surviving zones.

</details>

## The real cloud against what we built

| | AWS | Azure | Google Cloud | This lab |
|---|---|---|---|---|
| central egress | an egress VPC with NAT gateways, spokes' `0.0.0.0/0` to the transit gateway | the hub virtual network's Azure Firewall is "the primary egress point" for peered spokes; the spokes' user-defined routes send traffic to it | Cloud NAT, configured on a Cloud Router "in the region of the subnets that require NAT" | `vpc-egress`, `natgw`, `igw` |
| what does the translating | the NAT gateway, then the internet gateway to the elastic IP address | the firewall's public addresses; an Azure NAT Gateway can be attached to the firewall's subnet | "a distributed, software-defined managed service", no proxy VMs | `natgw` (masquerade), `igw` (one-to-one map) |
| across networks | through the transit gateway | a NAT gateway "can't span multiple virtual networks", so spokes go through the hub's firewall | a Cloud NAT gateway serves subnets "in a single region and a single VPC network", and not VMs in a peered network | through `hub` |
| unsolicited inbound | not through a NAT gateway | not through a NAT gateway | not through Cloud NAT | `natgw` accepts only replies |
| keeping spokes apart | blackhole routes in the transit gateway's table | firewall rules, routes | firewall rules | `10.0.0.0/8` blackhole in `rt-spokes` |

## Summary

- A public NAT gateway involves two translations: the NAT gateway maps the instance's address to its own private address, and the internet gateway maps that to the elastic IP address.
- You built one egress VPC whose NAT gateway serves both prod and dev through the transit gateway.
- A request to the Internet is looked up in four route tables: the spoke's subnet, the hub's table for the spokes, the attachment subnet and the NAT gateway's subnet.
- Traffic arriving from the transit gateway follows the route table of the attachment's subnet, whatever its destination.
- The NAT gateway's subnet needs a route for the spokes' ranges back to the transit gateway, or replies leave by the internet gateway and are lost.
- You read the source address on the Internet side and saw only the elastic IP address, which is the one a partner would put on an allow list.
- Without the blackhole route, the default route to the NAT gateway would join prod to dev and hide the sender's address.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Public NAT gateway | lets instances in private subnets connect out, with no unsolicited inbound connections | Concepts for this lab |
| Elastic IP address | the public address the internet gateway maps the NAT gateway's private address to | Concepts for this lab |
| Internet gateway | the VPC's way to the Internet; it makes the second of the two translations | Concepts for this lab |
| Central egress | one VPC with the NAT gateway, and every spoke's Internet traffic sent there | Concepts for this lab |
| Attachment subnet | the subnet that holds the transit gateway's network interfaces | Concepts for this lab |
| Network Address Port Translation (NAPT) | many private addresses and ports mapped to one address and its ports | Concepts for this lab |
| One-armed | receives and sends every packet through the same port | Part 2 |
| Blackhole route | here, the route that stops the default route from joining the spokes | Part 3 |

## Verify

```console
labctl check cloud-transit-hub-centralized-egress
```

## Security lens

- **One exit, one place to watch.** Every spoke's Internet traffic now crosses `vpc-egress`. AWS lists the controls for this design: security groups on the source instances, blackhole routes in the transit gateway's tables, and the network access control list (ACL) of the NAT gateway's subnet.
- **Outbound only, not harmless.** A NAT gateway stops unsolicited inbound connections, but an infected VM can still send data out. Watch what leaves: on `natgw`, `conntrack -L` lists every connection with the spoke's real address on one side and the NAT gateway's on the other. The `cloud-inspection` module records the same with flow logs.
- **The hairpin is a bypass.** Traffic that enters the NAT gateway from the hub and goes straight back to the hub is a hairpin. A missing blackhole lets the NAT gateway connect spokes that the route tables keep apart, and the target sees only `10.4.1.20`. Check `rt-spokes` for its blackhole after every change: `ip route show vrf rt-spokes 10.0.0.0/8` on `hub`, `cloud-show routes rt-spokes` on `ctl`.

## Further consideration

1. AWS recommends one NAT gateway per Availability Zone, with each attachment subnet's table pointing at the NAT gateway in its own zone, to keep traffic in that zone. What would `vpc-egress` need to look like for two zones, and what happens to the spokes in zone A if zone A's NAT gateway fails?
2. The whitepaper notes that centralizing adds a transit gateway data processing charge, and that a VPC sending very large amounts of data might be better off with its own NAT gateway. Which of Pellmoor's spokes would you measure first, and with what in this lab?

## Reference

- [AWS, *NAT gateways*](https://docs.aws.amazon.com/vpc/latest/userguide/vpc-nat-gateway.html) (Amazon VPC User Guide): public and private NAT gateways, the elastic IP address at creation, the two translations, no unsolicited inbound connections, the elastic IP address used only with an internet gateway in the same VPC (Concepts, Part 3, comparison)
- [AWS, *NAT gateway basics*](https://docs.aws.amazon.com/vpc/latest/userguide/nat-gateway-basics.html): a NAT gateway per Availability Zone, resources in other zones losing Internet access (Going deeper)
- [Google Cloud, *Cloud NAT product interactions*](https://docs.cloud.google.com/nat/docs/nat-product-interactions): one region and one VPC network per gateway, no NAT for VMs in peered networks (comparison)
- [AWS whitepaper, *Using the NAT gateway for centralized IPv4 egress*](https://docs.aws.amazon.com/whitepapers/latest/building-scalable-secure-multi-vpc-network-infrastructure/using-nat-gateway-for-centralized-egress.html): the egress VPC, the attachment subnet's table, the static route back to the transit gateway, the `10.0.0.0/8` blackhole, the data processing charge, one NAT gateway per Availability Zone, the security controls (Introduction, Concepts, Parts 1 and 3, Security lens, Further consideration)
- [AWS, *How AWS Transit Gateway works*](https://docs.aws.amazon.com/vpc/latest/tgw/how-transit-gateways-work.html): blackhole routes; the centralized NAT example with `0.0.0.0/0` in each spoke's table and an optional blackhole per VPC range (Part 2)
- Terraform AWS provider, [`aws_nat_gateway`](https://github.com/hashicorp/terraform-provider-aws/blob/main/website/docs/r/nat_gateway.html.markdown): `connectivity_type`, `allocation_id`, the recommended dependency on the internet gateway (Part 1)
- Terraform AWS provider, [`aws_route_table`](https://github.com/hashicorp/terraform-provider-aws/blob/main/website/docs/r/route_table.html.markdown): inline `route` blocks can't be used with `aws_route` resources (Part 2)
- Azure Architecture Center, [*Hub-spoke network topology in Azure*](https://learn.microsoft.com/en-us/azure/architecture/networking/architecture/hub-spoke): Azure Firewall as the primary egress point, a NAT gateway on the firewall's subnet (comparison)
- Microsoft Learn, [*What is Azure NAT Gateway?*](https://learn.microsoft.com/en-us/azure/nat-gateway/nat-overview): no unsolicited inbound connections, a NAT gateway can't span virtual networks, a `0.0.0.0/0` user-defined route to a virtual appliance overrides it (comparison)
- Google Cloud, [*Cloud NAT overview*](https://docs.cloud.google.com/nat/docs/overview): distributed and software-defined, no proxy VMs, configured on a Cloud Router per region, no unsolicited inbound connections (comparison)
- RFC 1631, [*The IP Network Address Translator (NAT)*](https://www.rfc-editor.org/rfc/rfc1631.html), K. Egevang, P. Francis, May 1994: address depletion, NAT as a short-term solution, its drawbacks (Introduction)
- RFC 3022, [*Traditional IP Network Address Translator (Traditional NAT)*](https://www.rfc-editor.org/rfc/rfc3022.html), P. Srisuresh, K. Egevang, January 2001: NAPT, sessions outbound from the private network (Introduction, Concepts)
