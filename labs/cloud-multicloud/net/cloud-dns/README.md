# Names between clouds: DNS straight across the tunnels, and only the paths you meant

## Introduction

**What it is, and the problem it solves.** The Domain Name System (DNS) turns a name such as
`app1.aws.kestrel.internal` into an address, so that a job keeps working when a machine moves. Each cloud
answers names in a private zone only for its own networks: a virtual machine (VM) in Azure can't ask
Amazon Web Services (AWS) about a name in the private zone of an AWS Virtual Private Cloud (VPC), and
the reverse. Both clouds sell the fix, a resolver with a door in and a door out, and this lab joins the
two clouds' resolvers across the Virtual Private Network (VPN) tunnels. Its last Part closes a second gap in the same network: paths between sites that nobody planned.

**Where it came from.** `cloud-multicloud-primer` tells how the two clouds' networks fit together. This
lab's own story starts with DNS itself, and with the clouds' doors.

**Why names were split up in the first place.** The DNS specification, Request for Comments (RFC) 1034 (P. Mockapetris, November 1987), recalls that before DNS every host's name sat in one file kept by the Network Information Center (NIC), and local organizations "had to wait for the NIC to change" that file before their own changes were visible ([RFC 1034 §2.1](https://www.rfc-editor.org/rfc/rfc1034.html#section-2.1)). DNS's answer was a database "maintained in a distributed manner", with the creating and deleting of names distributed too ([§2.2](https://www.rfc-editor.org/rfc/rfc1034.html#section-2.2)).

**Why the clouds built doors.** AWS announced Route 53 Resolver on November 19, 2018 for customers with workloads in VPCs and on premises who "also need to resolve private DNS records hosted on-premises", and for the opposite direction too ([AWS What's New, *Amazon Route 53 Announces Amazon Route 53 Resolver*](https://aws.amazon.com/about-aws/whats-new/2018/11/amazon-route-53-announces-resolver-with-support-for-dns-resolution-over-direct-connect-and-vpn/)). Azure DNS Private Resolver became generally available on October 18, 2022. Its announcement, by Sergio Figueiredo, says it lets on-premises networks query Azure's private zones, and the reverse, "without deploying virtual machine-based DNS servers" ([Azure blog, *Announcing Azure DNS Private Resolver general availability*](https://azure.microsoft.com/en-us/blog/announcing-azure-dns-private-resolver-general-availability/)). Both announcements talk about a data center; this lab puts another cloud in its place.

**Where this lab fits.** This is the fourth and last lab of the `cloud-multicloud-net` series, in the Cloud
area's last module. It keeps the tunnels from `cloud-multicloud-net-cloud-to-cloud`, the packet-size fix
from `cloud-multicloud-net-mtu-path` and the OpenTofu code and state from `cloud-multicloud-net-as-code`.
After it, `cloud-multicloud-troubleshooting` works tickets on the finished network.

## Before you start

You should know the parts of DNS: zones, records, the resolver a machine asks, and a query and its answer. The lessons this lab builds on:

- `cloud-multicloud-net-as-code`: the series' earlier steps; this lab starts with their solutions applied, so `vpc-app` is `module.app` and the state is in the bucket `kestrel-tofu-state`.
- `cloud-dns-resolve-inbound-endpoint` and `cloud-dns-resolve-outbound-forwarding`: the same two endpoints between one VPC and a data center, if they are new to you.
- `cloud-multicloud-primer`, Part 4: who learns which prefix when two VPNs share one route table.

## Scenario

Kestrel Water's two clouds are joined by two virtual private network (VPN) tunnels, the report fits through them, and the Amazon Web Services (AWS) side is OpenTofu with its state in a bucket, reached through the lab's application programming interface (API). People still type addresses. The reporting job on `azvm` is configured with `10.20.1.10`, and the next time `app1` moves, it breaks.

Each cloud already has a private Domain Name System (DNS) zone for its own machines, `aws.kestrel.internal` in AWS and `azure.kestrel.internal` in Azure, but neither cloud can see the other's. `app1` lives in the virtual private cloud (VPC) `vpc-app`; the transit gateway is autonomous system (AS) 64512; the data center has its own local area network (LAN).

Your job: let `azvm` resolve `app1.aws.kestrel.internal`, and `app1` resolve `azvm.azure.kestrel.internal`, with each query going straight across the tunnels and not through the data center. On the AWS side you write the Route 53 pieces in OpenTofu; on the Azure side you build the DNS private resolver by hand. Last, close a path nobody planned: the data center reaches Azure through the AWS transit gateway, and Azure reaches the data center.

| Node | Role | Addresses |
|---|---|---|
| `ctl` | you: OpenTofu in `/root/cloud` (state in the bucket), `cloud-show` | `10.250.0.10` |
| `vrouter` | `vpc-app`'s VPC router; it also plays the VPC's resolver, `10.20.0.2`, and every Resolver endpoint's addresses, on its dummy interface `rslv0` | `eth1` `10.20.1.1`, `eth2` `10.255.1.0` |
| `app1` | the virtual machine (VM) in `vpc-app` | `10.20.1.10` |
| `hub` | the transit gateway (AS 64512), route table `tgw-rt`, the AWS ends of both VPNs | `eth1` `10.255.1.1`, tunnels on `eth2` |
| `azgw` | **built by hand**: `vnet-hub`'s VPN gateway (AS 65515) and its routing | `eth2` `10.30.1.1`, `eth3` `10.30.2.1` and `10.30.3.1` |
| `azdns` | **built by hand**: Azure DNS at `168.63.129.16`, and the DNS private resolver `dnspr-hub` you build | `eth1` `10.30.2.4` (outbound endpoint), later `10.30.3.4` (inbound endpoint) |
| `azvm` | the VM in `vnet-hub`; its DNS server is `168.63.129.16` | `10.30.1.10` |
| `onprem1`, `lan1` | the data center (AS 65010) and a server on its LAN | `192.168.10.10` |

## Concepts for this lab

**Private names stay inside their cloud.** A private zone is answered only by its own cloud's resolver, and only for the networks it is linked to. In AWS, a private hosted zone associated with a VPC is answered by the VPC's resolver at the VPC's base address plus 2, here `10.20.0.2`, and only while the VPC has both `enableDnsSupport` and `enableDnsHostnames` on.

In Azure, a private DNS zone with a virtual network link is answered at `168.63.129.16`, the address where Azure answers every VM that uses Azure-provided DNS.

Neither address can be reached from outside its own network. `azvm` asking `10.20.0.2` gets nothing, and the same goes for `app1` asking `168.63.129.16`.

**Endpoints are the doors.** Both clouds add a pair of doors with addresses in your own subnets:

| | AWS: Route 53 VPC Resolver (formerly Route 53 Resolver) | Azure: DNS Private Resolver |
|---|---|---|
| a door **in** (others ask your names) | an **inbound endpoint**: at least two addresses, AWS recommends two Availability Zones; a security group with inbound rules for the User Datagram Protocol (UDP) and the Transmission Control Protocol (TCP), port 53 | an **inbound endpoint**: an address in a subnet of its own, delegated to `Microsoft.Network/dnsResolvers` |
| a door **out** (you ask others' names) | an **outbound endpoint**: the source address of every forwarded query | an **outbound endpoint**: in a second dedicated subnet |
| which names go out, and where | a **Resolver rule** of type `FORWARD` for a domain and its subdomains, with target addresses, **associated** with a VPC | a **DNS forwarding ruleset** of rules (domain, target addresses), linked to virtual networks; the longest suffix wins |

So each direction needs three things: a rule on the asking side, an outbound endpoint to send it from, and an inbound endpoint on the answering side. Two directions make six objects, three in each cloud.

**Why names are split up at all.** DNS spreads names over many servers by design, so that each organization can change its own; the Introduction tells how that came about. A private zone keeps that split but answers only inside its own networks, so another network needs a way in.

**Forwarding, in the standard's words.** The DNS terminology Request for Comments (RFC) defines forwarding as one server sending a query, with recursion desired, "to another server to resolve that query" ([RFC 9499 §6](https://www.rfc-editor.org/rfc/rfc9499.html#section-6)). AWS's rules and Azure's rulesets do this for chosen domains only. The trade-off is a dependency: a forwarded name resolves only while the path to the target and the target itself are up.

**Two filters, two addresses.** The query that reaches an inbound endpoint comes *from the other cloud's outbound endpoint*, not from the VM that asked. The VM asks its own resolver, and its resolver forwards. So the security group on AWS's inbound endpoint allows Azure's outbound endpoint.

Azure gives an outbound endpoint a dedicated subnet but no fixed address of its own, so the rule names that subnet, `dns-outbound`, `10.30.2.0/24`, where no other resource may live (here the queries leave from `10.30.2.4`). It does not allow `azvm`.

The access rule on Azure's inbound endpoint likewise allows AWS's two outbound addresses.

**Why port 53 over TCP as well as UDP.** Most DNS transactions use UDP, but RFC 7766 made TCP support "a REQUIRED part of a full DNS protocol implementation". It notes that DNS Security (DNSSEC) and IPv6 have increased response sizes, and that blocking DNS over TCP "will probably result in resolution failure and/or application-level timeouts" ([RFC 7766 §1](https://www.rfc-editor.org/rfc/rfc7766.html#section-1)).

RFC 8900 describes how the switch happens: a response over the size limit is truncated, "signaling to the client to re-query using TCP" ([RFC 8900 §5.1](https://www.rfc-editor.org/rfc/rfc8900.html#section-5.1)). A security group that allowed only UDP would pass small answers and block the retry that a truncated one needs.

**Who learns what over one route table.** In `cloud-multicloud-net-cloud-to-cloud` both VPNs were associated with `tgw-rt` and propagated into it. AWS says the routes in the table a VPN attachment is associated with are the ones advertised to its customer gateway over the Border Gateway Protocol (BGP). `tgw-rt` holds the data center's `192.168.10.0/24` and Azure's `10.30.0.0/16`, so each learns the other's, and the transit gateway carries their traffic: **transit** that nobody planned or pays attention to.

The fix is the pattern AWS's *Isolated VPCs* example uses. Give the VPNs a table they are associated with, which only the VPC propagates into. Here each VPN gets a table of its own, so neither table holds the other VPN's routes.

<details class="deeper"><summary>What the lab simplifies</summary>

- **Azure has no API here.** `azdns` runs one DNS server, Unbound, that plays Azure DNS for `vnet-hub` (`168.63.129.16`, with the private zone) and both of `dnspr-hub`'s endpoints. You write its files under `/etc/unbound/dnspr-hub/`; `azdns-apply` checks them and restarts Unbound, the lab's stand-in for saving the resource in the portal. The inbound endpoint's `access-control` lines stand in for whatever filters the path to it.
- **The AWS side** is moto, the mock of AWS that stores what you create, and cloudsync, which builds the network from it, as before. cloudsync turns the zone, endpoints and rules into Unbound instances on `vrouter`, puts each endpoint address on `rslv0`, and sends each address's packets by its subnet's route table. It enforces both endpoints' security groups: the inbound endpoint's rules sit in the `r53in` table of `vrouter`'s nftables, and the outbound endpoint's outbound rules in the `r53out` table, as `cloud-show dns` and `nft list ruleset` on `vrouter` show.
- **Availability Zones.** In AWS, a transit gateway reaches only resources in Availability Zones where its VPC attachment has a subnet. Real code would add `res-b`'s zone to the attachment's `subnet_ids`. The lab's attachment is one link that every subnet uses.

</details>

## Part 1 — Azure asks AWS

**Why.** The reporting job on `azvm` should use a name. Its DNS server is Azure DNS, and Azure DNS has never heard of `aws.kestrel.internal`.

**How.** Three objects, two on the AWS side:

1. On the AWS side, with OpenTofu: DNS turned on in the spoke module (both VPC attributes), the private hosted zone `aws.kestrel.internal` with `app1`'s record, two subnets `res-a` and `res-b` for the endpoints with a route table that sends `10.30.0.0/16` to the transit gateway (the answers have to get back), a security group `dns-in`, and the inbound endpoint `in-azure` on `10.20.2.10` and `10.20.3.10`.
2. On the Azure side, by hand on `azdns`: the outbound endpoint (queries leave from `10.30.2.4`) and the ruleset `rs-hub` with one rule, `aws.kestrel.internal` to the two inbound addresses.

```show
title: azvm asks for app1.aws.kestrel.internal
text: Step through one query after Task 1, from azvm to the AWS side's resolver and back.
simplifies: The tunnel is drawn as one link; the answer comes back on the same hops.
stage:
  nodes:
    azvm: {at: [40, 80], kind: host, label: "azvm"}
    azdns: {at: [40, 260], kind: server, label: "Azure DNS + dnspr-hub"}
    azgw: {at: [300, 170], kind: gateway, label: "azgw"}
    hub: {at: [560, 170], kind: router, label: "transit gateway"}
    vrouter: {at: [820, 170], kind: router, label: "VPC resolver"}
  links: [azvm-azgw, azdns-azgw, {azgw-hub: "IPsec"}, hub-vrouter]
tables:
  "the query":
    columns: [field, value]
    rows: []
simulate:
  - caption: "azvm asks its DNS server, 168.63.129.16, as every Azure VM with Azure-provided DNS does."
    send: [{path: [azvm, azgw, azdns], label: "A app1.aws…?", color: "#1c7ed6"}]
    tables: {"the query": {set: [["from", "10.30.1.10"], ["to", "168.63.129.16"]]}}
  - caption: "No private zone of vnet-hub holds the name, so the ruleset is read: the rule for aws.kestrel.internal matches. The query leaves from the outbound endpoint."
    send: [{path: [azdns, azgw, hub, vrouter], label: "A app1.aws…?", color: "#1c7ed6"}]
    tables: {"the query": {set: [["from", "10.30.2.4 (outbound endpoint)"], ["to", "10.20.2.10 (inbound endpoint)"]]}}
  - caption: "The inbound endpoint's security group admits the dns-outbound subnet on port 53. The VPC's resolver answers from the private zone."
    send: [{path: [vrouter, hub, azgw, azdns], label: "10.20.1.10", color: "#c2255c"}]
    ports: {vrouter:hub: {text: "dns-in admits it", tone: ok}}
  - caption: "Azure DNS hands the answer to azvm. azvm never talked to AWS itself."
    send: [{path: [azdns, azgw, azvm], label: "10.20.1.10", color: "#c2255c"}]
    ports: {azvm:azgw: {text: "10.20.1.10", tone: ok}}
```

```show
title: DNS on the resolver's link
text: Live, after Task 1. Run the test azvm resolves app1.aws.kestrel.internal while the card is active; the query reaches azdns, and azdns sends its own query toward the AWS side on the same link.
live:
  link: azgw:eth3
  filter: DNS
  after: 1
```

**Predict.** Before Task 1, what does `azvm` get for `app1.aws.kestrel.internal`: an error at once, or nothing for a while? And after the AWS half of Task 1 but before the Azure half?

First, the starting state:

```bash on:azvm
cat /etc/resolv.conf
dig +time=3 +tries=1 app1.aws.kestrel.internal A
```

`dig` asks the server in `/etc/resolv.conf` unless `@server` names one. `+time=3` waits 3 seconds per try, and `+tries=1` tries once.

```text
nameserver 168.63.129.16
options timeout:2 attempts:2
;; communications error to 168.63.129.16#53: timed out

; <<>> DiG 9.18.49 <<>> +time=3 +tries=1 app1.aws.kestrel.internal A
;; global options: +cmd
;; no servers could be reached
```

**Task 1.** Build the path from Azure to AWS: the AWS half with OpenTofu on `ctl`, the Azure half by hand on `azdns`.

On `ctl`, turn DNS on in the module. `sed -i` edits the file in place, replacing the `cidr_block` line of `aws_vpc.this` with itself plus the two attributes. This is a change to the module, so every root that calls it, `dev` included, will plan it at its next run:

```bash on:ctl
cd /root/cloud
sed -i 's/^  cidr_block = var.cidr$/  cidr_block           = var.cidr\n  enable_dns_support   = true\n  enable_dns_hostnames = true/' modules/spoke-vpc/main.tf
grep -A3 'resource "aws_vpc"' modules/spoke-vpc/main.tf
```

Then the zone, the subnets and the inbound endpoint, in `dns.tf`:

| Resource | Arguments that matter |
|---|---|
| `aws_route53_zone` | `name`, and a `vpc` block: a zone with a VPC is private, answered only for that VPC |
| `aws_route53_record` | `zone_id`, `name`, `type = "A"`, `ttl` in seconds, `records` |
| `aws_subnet` ×2 | one per Availability Zone (`availability_zone`), as AWS recommends for an endpoint's addresses |
| `aws_route_table` + 2 associations | `10.30.0.0/16` to the transit gateway: each endpoint address sends by its subnet's table |
| `aws_security_group` `dns-in` | inbound UDP and TCP 53 from `10.30.2.0/24`, the subnet Azure's outbound endpoint alone uses |
| `aws_route53_resolver_endpoint` | `direction = "INBOUND"`, `security_group_ids`, one `ip_address` block (`subnet_id`, `ip`) per address; `timeouts` give moto's create time room |

```bash on:ctl
cat > /root/cloud/dns.tf <<'TF'
# Route 53 for vpc-app: a private zone, and the Resolver's inbound endpoint that vnet-hub's resolver forwards to

resource "aws_route53_zone" "aws" {
  name = "aws.kestrel.internal"
  vpc {
    vpc_id = module.app.vpc_id
  }
}

resource "aws_route53_record" "app1" {
  zone_id = aws_route53_zone.aws.zone_id
  name    = "app1.aws.kestrel.internal"
  type    = "A"
  ttl     = 60
  records = ["10.20.1.10"]
}

# Two subnets for the endpoints' addresses, one per availability zone, and their route table: vnet-hub's range
# goes to the transit gateway, so the endpoints' answers find their way back
resource "aws_subnet" "res_a" {
  vpc_id            = module.app.vpc_id
  cidr_block        = "10.20.2.0/24"
  availability_zone = "us-east-1a"
  tags              = { Name = "res-a" }
}

resource "aws_subnet" "res_b" {
  vpc_id            = module.app.vpc_id
  cidr_block        = "10.20.3.0/24"
  availability_zone = "us-east-1b"
  tags              = { Name = "res-b" }
}

resource "aws_route_table" "res" {
  vpc_id = module.app.vpc_id
  tags   = { Name = "rt-res" }
  route {
    cidr_block         = "10.30.0.0/16"
    transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  }
}

resource "aws_route_table_association" "res_a" {
  subnet_id      = aws_subnet.res_a.id
  route_table_id = aws_route_table.res.id
}

resource "aws_route_table_association" "res_b" {
  subnet_id      = aws_subnet.res_b.id
  route_table_id = aws_route_table.res.id
}

# Only Azure's outbound endpoint may ask, over UDP and TCP port 53: its subnet dns-outbound, which no other
# resource may use (Azure shows no fixed source address for an outbound endpoint)
resource "aws_security_group" "dns_in" {
  name   = "dns-in"
  vpc_id = module.app.vpc_id
  ingress {
    from_port   = 53
    to_port     = 53
    protocol    = "udp"
    cidr_blocks = ["10.30.2.0/24"]
  }
  ingress {
    from_port   = 53
    to_port     = 53
    protocol    = "tcp"
    cidr_blocks = ["10.30.2.0/24"]
  }
}

resource "aws_route53_resolver_endpoint" "in" {
  timeouts {
    create = "3m"
    delete = "3m"
  }
  name               = "in-azure"
  direction          = "INBOUND"
  security_group_ids = [aws_security_group.dns_in.id]
  ip_address {
    subnet_id = aws_subnet.res_a.id
    ip        = "10.20.2.10"
  }
  ip_address {
    subnet_id = aws_subnet.res_b.id
    ip        = "10.20.3.10"
  }
}
TF
tofu apply -auto-approve -input=false -no-color
cloud-show dns
```

Now the Azure half, on `azdns`. A `server:` clause with `outgoing-interface` makes every forwarded query leave from the outbound endpoint's address. A `forward-zone` is one rule: `name` is the domain, with its subdomains, and each `forward-addr` is a target, `@53` its port:

```bash on:azdns
cat > /etc/unbound/dnspr-hub/outbound.conf <<'CONF'
# outbound endpoint out-hub: forwarded queries leave from 10.30.2.4, in the subnet dns-outbound
server:
  outgoing-interface: 10.30.2.4
# DNS forwarding ruleset rs-hub, linked to vnet-hub; rule aws: domain aws.kestrel.internal., state Enabled
forward-zone:
  name: "aws.kestrel.internal."
  forward-addr: 10.20.2.10@53
  forward-addr: 10.20.3.10@53
CONF
azdns-apply
```

Ask again from `azvm`, and read `azdns`'s log, which records each query with who asked:

```bash on:azvm
dig +time=3 +tries=1 app1.aws.kestrel.internal A
```

```bash on:azdns
tail -n 8 /var/log/unbound.log
```

```text
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 25416
;; flags: qr rd ra; QUERY: 1, ANSWER: 1, AUTHORITY: 0, ADDITIONAL: 1
… (dig's OPT and QUESTION sections trimmed)
;; ANSWER SECTION:
app1.aws.kestrel.internal. 30	IN	A	10.20.1.10

;; Query time: 25 msec
;; SERVER: 168.63.129.16#53(168.63.129.16) (UDP)
… (dig's last two lines and the log's start-up lines trimmed)
[1798240742] unbound[134:0] info: 10.30.1.10 app1.aws.kestrel.internal. A IN
[1798240742] unbound[134:0] info: 10.30.1.10 app1.aws.kestrel.internal. A IN NOERROR 0.012632 0 70
[1798240974] unbound[134:0] info: 10.30.1.10 app1.aws.kestrel.internal. A IN
[1798240974] unbound[134:0] info: 10.30.1.10 app1.aws.kestrel.internal. A IN NOERROR 0.021688 0 70
```

### What happened

`azvm` got `10.20.1.10` for `app1.aws.kestrel.internal`, from `168.63.129.16`, in 25 milliseconds. The answer has no `aa` (authoritative) flag, because Azure DNS didn't hold the zone: it forwarded the question and passed the answer on. `azdns`'s log shows each query from `10.30.1.10` and its `NOERROR` reply.

`cloud-show dns` lists the zone and the endpoint `in-azure` with both addresses, and `vrouter` holds them on `rslv0` beside `10.20.0.2`, each with an `ip rule` that sends its packets by `rt-res`.

The time to live (TTL) of 30 is the lab's own: `azdns` keeps answers at most 30 seconds, so a change shows quickly.

<details class="deeper"><summary>Answer</summary>

The Predict: nothing for a while. Before Task 1, Azure DNS had no rule for the name and tried to look it up on the public DNS, which this lab has no route to, so `dig` gave up after its 3 seconds with `no servers could be reached`. A resolver with a way to the Internet would have come back with a negative answer instead, since the name exists only in a private zone.

After the AWS half alone, the result is the same: the zone and the door exist, but nobody in Azure knows to knock on it. Each half is useless without the other.

</details>

```quiz
question: "The inbound endpoint's security group allows 10.30.2.0/24, the outbound endpoint's subnet. Why not azvm's 10.30.1.10?"
choices:
  - text: "azvm asks its own DNS server; the query that crosses the tunnels is azdns's, sent from the outbound endpoint's address"
    correct: true
    why: "A forwarded query is a new query from the forwarder. The endpoint never sees the VM that started it."
  - text: "Security groups can't match addresses in another cloud"
    why: "They match any CIDR; 10.30.2.0/24 is in vnet-hub too."
  - text: "azvm's queries are encrypted by the tunnel, so the group can't read the source"
    why: "The tunnel ends at hub; inside the VPC the packet is plain again, with its real source."
```

## Part 2 — AWS asks Azure

**Why.** The other direction: a job on `app1` should reach `azvm.azure.kestrel.internal`. `app1` asks its VPC's resolver, `10.20.0.2`, which knows its own zone and the public Internet, not Azure's zone.

**How.** The mirror image of Part 1, with the roles swapped:

1. On the AWS side: an outbound endpoint `out-azure` on `10.20.2.20` and `10.20.3.20`, a `FORWARD` rule for `azure.kestrel.internal` to `10.30.3.4`, and the rule's association with `vpc-app`. A rule does nothing until it is associated with a VPC.
2. On the Azure side: the inbound endpoint, `10.30.3.4` in the subnet `dns-inbound`, which answers as Azure DNS does for `vnet-hub`, private zone included. Only the AWS side's two outbound addresses may ask it.

```show
title: app1 asks for azvm.azure.kestrel.internal
text: Step through one query after Task 2.
simplifies: The tunnel is drawn as one link.
stage:
  nodes:
    app1: {at: [40, 170], kind: server, label: "app1"}
    vrouter: {at: [280, 170], kind: router, label: "VPC resolver 10.20.0.2"}
    hub: {at: [520, 170], kind: router, label: "transit gateway"}
    azgw: {at: [760, 170], kind: gateway, label: "azgw"}
    azdns: {at: [960, 170], kind: server, label: "dnspr-hub inbound"}
  links: [app1-vrouter, vrouter-hub, {hub-azgw: "IPsec"}, azgw-azdns]
tables:
  "the query":
    columns: [field, value]
    rows: []
simulate:
  - caption: "app1 asks the VPC's resolver at 10.20.0.2."
    send: [{from: app1, to: vrouter, label: "A azvm.azure…?", color: "#1c7ed6"}]
  - caption: "The rule azure, associated with vpc-app, matches the name: the resolver forwards it from the outbound endpoint, by res-a's route table, to the transit gateway."
    send: [{path: [vrouter, hub, azgw, azdns], label: "A azvm.azure…?", color: "#1c7ed6"}]
    tables: {"the query": {set: [["from", "10.20.2.20 or 10.20.3.20"], ["to", "10.30.3.4"]]}}
  - caption: "The inbound endpoint lets in the AWS outbound addresses and answers from the private zone linked to vnet-hub."
    send: [{path: [azdns, azgw, hub, vrouter], label: "10.30.1.10", color: "#c2255c"}]
  - caption: "The VPC's resolver answers app1."
    send: [{from: vrouter, to: app1, label: "10.30.1.10", color: "#c2255c"}]
    ports: {app1:vrouter: {text: "10.30.1.10", tone: ok}}
```

**Predict.** Suppose you create the outbound endpoint and the rule, but not the association. What does `app1` get for `azvm.azure.kestrel.internal`, and from where?

**Task 2.** Build the path from AWS to Azure: the rule and outbound endpoint on `ctl`, the inbound endpoint on `azdns`.

| Resource | Arguments that matter |
|---|---|
| `aws_security_group` `dns-out` | outbound UDP and TCP 53 to `10.30.3.4/32`; AWS requires a group, and this model doesn't enforce an outbound endpoint's |
| `aws_route53_resolver_endpoint` `out` | `direction = "OUTBOUND"`, one address in each of `res-a` and `res-b` |
| `aws_route53_resolver_rule` | `rule_type = "FORWARD"`, `domain_name`, `resolver_endpoint_id`, one `target_ip` block per target |
| `aws_route53_resolver_rule_association` | `resolver_rule_id` and `vpc_id` |

```bash on:ctl
cat > /root/cloud/dns-out.tf <<'TF'
# Queries for Azure's private zone leave vpc-app from the outbound endpoint, to vnet-hub's inbound endpoint

resource "aws_security_group" "dns_out" {
  name   = "dns-out"
  vpc_id = module.app.vpc_id
  egress {
    from_port   = 53
    to_port     = 53
    protocol    = "udp"
    cidr_blocks = ["10.30.3.4/32"]
  }
  egress {
    from_port   = 53
    to_port     = 53
    protocol    = "tcp"
    cidr_blocks = ["10.30.3.4/32"]
  }
}

resource "aws_route53_resolver_endpoint" "out" {
  timeouts {
    create = "3m"
    delete = "3m"
  }
  name               = "out-azure"
  direction          = "OUTBOUND"
  security_group_ids = [aws_security_group.dns_out.id]
  ip_address {
    subnet_id = aws_subnet.res_a.id
    ip        = "10.20.2.20"
  }
  ip_address {
    subnet_id = aws_subnet.res_b.id
    ip        = "10.20.3.20"
  }
}

resource "aws_route53_resolver_rule" "azure" {
  name                 = "azure"
  domain_name          = "azure.kestrel.internal"
  rule_type            = "FORWARD"
  resolver_endpoint_id = aws_route53_resolver_endpoint.out.id
  target_ip {
    ip = "10.30.3.4"
  }
}

resource "aws_route53_resolver_rule_association" "azure" {
  resolver_rule_id = aws_route53_resolver_rule.azure.id
  vpc_id           = module.app.vpc_id
}
TF
cd /root/cloud && tofu apply -auto-approve -input=false -no-color
```

On `azdns`, the endpoint takes its address in `dns-inbound` (`ip addr replace` adds it, or leaves it if it is there). In Unbound, `interface` makes Unbound listen on that address too, and each `access-control ... allow` admits one source:

```bash on:azdns
ip addr replace 10.30.3.4/24 dev eth1
cat > /etc/unbound/dnspr-hub/inbound.conf <<'CONF'
# inbound endpoint in-hub: 10.30.3.4 in the subnet dns-inbound
server:
  interface: 10.30.3.4
  access-control: 10.20.2.20/32 allow
  access-control: 10.20.3.20/32 allow
CONF
azdns-apply
```

```bash on:app1
dig +time=3 +tries=1 @10.20.0.2 azvm.azure.kestrel.internal A
```

```bash on:azdns
tail -n 4 /var/log/unbound.log
```

```text
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 16648
;; flags: qr rd ra; QUERY: 1, ANSWER: 1, AUTHORITY: 0, ADDITIONAL: 1
… (dig's OPT and QUESTION sections trimmed)
;; ANSWER SECTION:
azvm.azure.kestrel.internal. 60	IN	A	10.30.1.10

;; Query time: 40 msec
;; SERVER: 10.20.0.2#53(10.20.0.2) (UDP)
… (dig's last two lines trimmed)
[1798241091] unbound[159:0] info: 10.20.2.20 azvm.azure.kestrel.internal. A IN
[1798241091] unbound[159:0] info: 10.20.2.20 azvm.azure.kestrel.internal. A IN NOERROR 0.000000 1 72
[1798241287] unbound[159:0] info: 10.20.3.20 azvm.azure.kestrel.internal. A IN
[1798241287] unbound[159:0] info: 10.20.3.20 azvm.azure.kestrel.internal. A IN NOERROR 0.000000 1 72
```

### What happened

`app1` got `10.30.1.10` from its own resolver, `10.20.0.2`. On `azdns`, the questions came from `10.20.2.20` and, later, `10.20.3.20`, the outbound endpoint's two addresses, and never from `app1`. Each reply took 0 seconds, and the `1` after the time is Unbound's mark for a reply it didn't fetch from another server: Azure answered from the private zone itself.

`cloud-show dns` now lists `azure.kestrel.internal.` as a `FORWARD` rule through the outbound endpoint to `10.30.3.4`, and on `vrouter` the resolver's `forward-zone` for that name points at a second Unbound that sends from the endpoint's addresses.

<details class="deeper"><summary>Answer</summary>

The Predict: without the association, the rule exists but no VPC uses it, so `vpc-app`'s resolver treats `azure.kestrel.internal` like any other name and tries the public DNS. In the first capture behind this workbook, after Task 1 and before Task 2, the same `dig` from `app1` came back at once with `status: SERVFAIL`. That is the lab's resolver failing to reach any public server, not Azure saying no.

</details>

```quiz
question: "Kestrel adds a second VPC, vpc-data, that should also resolve azure.kestrel.internal. What is the least it needs on the AWS side?"
choices:
  - text: "One more association of the existing rule, with vpc-data"
    correct: true
    why: "A rule is associated with each VPC that should use it. The queries still leave from the outbound endpoint in vpc-app, whose subnets already have the path to Azure."
  - text: "A second outbound endpoint in vpc-data"
    why: "It would work, but one endpoint serves every VPC whose rules use it."
  - text: "A second inbound endpoint in Azure"
    why: "Azure's one inbound endpoint answers any address its access rules allow."
```

## Part 3 — Only the paths you meant

**Why.** DNS now crosses between the clouds directly. Something else crosses too, and nobody built it on purpose: `lan1` in the data center can reach `azvm`, through the AWS transit gateway. The data center's firewall team never reviewed that path, and when either VPN flaps, traffic between the data center and Azure moves with it.

**How.** Read who learns what, then give each VPN a transit gateway route table of its own, `tgw-rt-dc` and `tgw-rt-azure`, which only `vpc-app` propagates into. `tgw-rt` stays as it is for `vpc-app`'s own attachment, so `vpc-app` still reaches both. Changing a VPN's association replaces the association resource, so each VPN's BGP sessions restart once.

```show
title: One shared table against one table per VPN
text: Step through what each VPN learns before and after Task 3.
simplifies: Each VPN is drawn as one link; both tunnels of each carry the same routes.
stage:
  nodes:
    onprem1: {at: [60, 80], kind: router, label: "data center"}
    hub: {at: [420, 170], kind: router, label: "transit gateway"}
    azgw: {at: [780, 80], kind: gateway, label: "Azure"}
    vrouter: {at: [420, 340], kind: router, label: "vpc-app"}
  links: [onprem1-hub, hub-azgw, hub-vrouter]
tables:
  "advertised over BGP":
    columns: [to, prefixes]
    rows: []
simulate:
  - caption: "Before: both VPNs are associated with tgw-rt, which holds all three ranges. Each VPN is sent everything in it."
    send:
      - {from: hub, to: onprem1, label: "10.20/16, 10.30/16", color: "#c92a2a"}
      - {from: hub, to: azgw, label: "10.20/16, 192.168.10/24", color: "#c92a2a"}
    tables: {"advertised over BGP": {set: [["data center", "10.20.0.0/16, 10.30.0.0/16"], ["Azure", "10.20.0.0/16, 192.168.10.0/24"]]}}
  - caption: "So lan1's packets to azvm go in by one VPN and out by the other: the transit gateway is a path between them."
    send: [{path: [onprem1, hub, azgw], label: "lan1 → azvm", color: "#e8590c"}]
    ports: {hub:azgw: {text: "transit", tone: bad}}
  - caption: "After: each VPN is associated with its own table, and only vpc-app propagates into it."
    send:
      - {from: hub, to: onprem1, label: "10.20/16", color: "#2b8a3e"}
      - {from: hub, to: azgw, label: "10.20/16", color: "#2b8a3e"}
    tables: {"advertised over BGP": {set: [["data center", "10.20.0.0/16"], ["Azure", "10.20.0.0/16"]]}}
    ports: {hub:azgw: null}
  - caption: "tgw-rt, used by vpc-app's attachment, still has both VPNs' routes: app1 reaches both sites, and they no longer reach each other."
    send: [{path: [vrouter, hub, onprem1], label: "app1 → lan1", color: "#e8590c"}, {path: [vrouter, hub, azgw], label: "app1 → azvm", color: "#e8590c", at: 0.5}]
```

First, see the path as it is. `traceroute -n` prints addresses, `-q1` sends one probe per hop and `-w1` waits a second for each:

```bash on:lan1
traceroute -n -q1 -w1 10.30.1.10
```

```bash on:onprem1
ip -4 route show proto bgp
```

```text
traceroute to 10.30.1.10 (10.30.1.10), 30 hops max, 60 byte packets
 1  192.168.10.1  1.763 ms
 2  169.254.10.1  1.941 ms
 3  169.254.21.2  0.894 ms
 4  10.30.1.10  1.084 ms
10.20.0.0/16 nhid 32 metric 20 
	nexthop via 169.254.10.1 dev tunnel1 weight 1 
	nexthop via 169.254.10.5 dev tunnel2 weight 1 
10.30.0.0/16 nhid 32 metric 20 
	nexthop via 169.254.10.1 dev tunnel1 weight 1 
	nexthop via 169.254.10.5 dev tunnel2 weight 1 
```

**Predict.** After Task 3, which routes will `onprem1` and `azgw` each learn over BGP? Will `azvm` still get an answer for `app1.aws.kestrel.internal`?

**Task 3.** On `ctl`, give each VPN a transit gateway route table of its own, which only `vpc-app` propagates into, and point each VPN's association at it.

`segments.tf` holds the two tables and `vpc-app`'s propagation into each. Then two `sed` commands change one line each: in the range from the `association` resource's first line to its closing `}`, the table `main` (`tgw-rt`) becomes the VPN's own:

```bash on:ctl
cat > /root/cloud/segments.tf <<'TF'
# One route table per VPN: what a VPN's attachment is associated with is what its BGP peers are sent
resource "aws_ec2_transit_gateway_route_table" "dc" {
  transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  tags               = { Name = "tgw-rt-dc" }
}

resource "aws_ec2_transit_gateway_route_table" "azure" {
  transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  tags               = { Name = "tgw-rt-azure" }
}

# vpc-app's range, and only it, in each VPN's table
resource "aws_ec2_transit_gateway_route_table_propagation" "app_to_dc" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.app.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.dc.id
}

resource "aws_ec2_transit_gateway_route_table_propagation" "app_to_azure" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.app.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.azure.id
}
TF
cd /root/cloud
sed -i '/resource "aws_ec2_transit_gateway_route_table_association" "dc"/,/^}/ s/aws_ec2_transit_gateway_route_table\.main\.id/aws_ec2_transit_gateway_route_table.dc.id/' vpn-dc.tf
sed -i '/resource "aws_ec2_transit_gateway_route_table_association" "azure"/,/^}/ s/aws_ec2_transit_gateway_route_table\.main\.id/aws_ec2_transit_gateway_route_table.azure.id/' vpn-azure.tf
tofu apply -auto-approve -input=false -no-color
cloud-show vpn
```

```text
… (tofu apply's output trimmed)
vpn-d514b080bdb820d7c available: customer gateway dc 198.51.100.10 AS 65010, on tgw-205f5dfb3bf3d0a2d
  attachment tgw-attach-0a869a03782e93910: associated with tgw-rt-dc; propagates to tgw-rt
vpn-248a9c26a69472129 available: customer gateway azure 192.0.2.10 AS 65515, on tgw-205f5dfb3bf3d0a2d
  attachment tgw-attach-18a3fd9c8dc86cd18: associated with tgw-rt-azure; propagates to tgw-rt
```

Give BGP half a minute, then read both sides and test both paths:

```bash on:onprem1
ip -4 route show proto bgp
```

```bash on:azgw
ip -4 route show proto bgp
```

```bash on:lan1
ping -c 2 -W 1 10.20.1.10
ping -c 2 -W 1 10.30.1.10
```

```text
10.20.0.0/16 nhid 32 metric 20 
	nexthop via 169.254.10.1 dev tunnel1 weight 1 
	nexthop via 169.254.10.5 dev tunnel2 weight 1 
10.20.0.0/16 nhid 45 metric 20 
	nexthop via 169.254.21.1 dev aws1 weight 1 
	nexthop via 169.254.22.1 dev aws2 weight 1 
PING 10.20.1.10 (10.20.1.10) 56(84) bytes of data.
64 bytes from 10.20.1.10: icmp_seq=1 ttl=61 time=1.88 ms
64 bytes from 10.20.1.10: icmp_seq=2 ttl=61 time=7.59 ms

--- 10.20.1.10 ping statistics ---
2 packets transmitted, 2 received, 0% packet loss, time 1002ms
rtt min/avg/max/mdev = 1.879/4.734/7.589/2.855 ms
PING 10.30.1.10 (10.30.1.10) 56(84) bytes of data.
From 192.168.10.1 icmp_seq=1 Destination Net Unreachable
From 192.168.10.1 icmp_seq=2 Destination Net Unreachable

--- 10.30.1.10 ping statistics ---
2 packets transmitted, 0 received, +2 errors, 100% packet loss, time 1046ms
```

### What happened

Before Task 3, `lan1`'s `traceroute` to `azvm` went `onprem1`, then `169.254.10.1` (the transit gateway's end of the data center's tunnel 1), then `169.254.21.2` (`azgw`'s end of the Azure tunnel 1): in by one VPN and out by the other. `onprem1` had learned `10.30.0.0/16` over both of its tunnels, and `azgw` had learned `192.168.10.0/24` the same way.

After Task 3, `cloud-show vpn` shows each VPN associated with its own table, still propagating into `tgw-rt`. Over BGP, `onprem1` and `azgw` each learn only `10.20.0.0/16`, over both tunnels. `lan1` still reaches `app1`, while its ping to `azvm` now ends at its own gateway: `onprem1` (`192.168.10.1`) answers `Destination Net Unreachable`, because it has no route to `10.30.0.0/16` at all.

DNS between the clouds still works: `azvm` gets `10.20.1.10` and `app1` gets `10.30.1.10`, because both directions go between the VPC and one VPN, never between the two VPNs.

<details class="deeper"><summary>Answer, and what the hub did</summary>

The Predict: each side learns `vpc-app`'s `10.20.0.0/16` and nothing else, and DNS keeps working. On `hub`, each transit gateway route table is a Virtual Routing and Forwarding (VRF) table. After the apply, `tgw-rt-dc` holds `10.20.0.0/16` toward the attachment and the data center's own `192.168.10.0/24`, `tgw-rt-azure` holds `10.20.0.0/16` and Azure's `10.30.0.0/16`, and `tgw-rt` still holds all three.

cloudsync's log shows each VPN's BGP sessions removed from `tgw-rt` and set up again in its own VRF, the one restart Task 3 costs. A plan after the apply exits 0.

</details>

```quiz
question: "Why does Task 3 give each VPN a table of its own, instead of one table tgw-rt-vpn that both VPNs are associated with?"
choices:
  - text: "Either works on AWS, where only the VPC propagates into the VPN table; separate tables also let each site get different ranges later"
    correct: true
    why: "AWS advertises to a VPN what is in its associated table. With only vpc-app's propagation, a shared VPN table carries no site's range either. Separate tables cost nothing and keep each site's view its own."
  - text: "A route table can't be associated with two VPN attachments"
    why: "A table can be associated with zero to many attachments; one attachment has one table."
  - text: "Propagation only works into a table with one attachment"
    why: "An attachment can propagate into many tables, and a table can take propagations from many attachments."
```

## The real cloud against what we built

| | The real clouds | This lab |
|---|---|---|
| the VPC's resolver | Route 53 VPC Resolver at base + 2, `10.20.0.2`, in every VPC | Unbound on `vrouter`, built by cloudsync from what moto holds (`/etc/pyite/r53/vpc-app/`) |
| AWS endpoints | an elastic network interface per address, in its subnet and Availability Zone | addresses on `vrouter`'s `rslv0`, each sending by its subnet's route table |
| the transit gateway and Availability Zones | reaches only resources in zones where its VPC attachment has a subnet | one attachment link for every subnet |
| Azure DNS | `168.63.129.16`, answering every VM with Azure-provided DNS, with the private zones linked to its virtual network | one Unbound on `azdns`, a `static` local zone for `azure.kestrel.internal` |
| Azure's endpoints | an inbound and an outbound endpoint, each in a dedicated subnet delegated to `Microsoft.Network/dnsResolvers`, `/28` to `/24` | two addresses on `azdns`'s one interface, files under `/etc/unbound/dnspr-hub/` |
| Azure's ruleset | a resource with up to 1,000 rules, linked to virtual networks, longest suffix first | `forward-zone` clauses in one file |
| who may ask | AWS: the inbound endpoint's security group; Azure: the documented endpoint properties have no source filter, so any filter sits on the network path | `vrouter`'s nftables rules from `dns-in`; `access-control` lines on `azdns` |
| what a VPN learns | the routes in the table its attachment is associated with, over BGP | the same rule, built as one Virtual Routing and Forwarding (VRF) table per transit gateway route table on `hub` |

## Summary

- A private zone is answered only by its own cloud's resolver, for the networks it is linked to, so neither cloud can resolve the other's names by itself.
- An inbound endpoint lets others ask your names. An outbound endpoint is where your own forwarded queries leave from.
- Each direction needs three things: a rule on the asking side, an outbound endpoint to send from, and an inbound endpoint on the answering side. You built all six, three in each cloud.
- A forwarded query comes from the forwarder, not from the machine that asked, so an inbound endpoint's filter must allow the other cloud's outbound endpoint.
- Port 53 must be open over TCP as well as UDP, because a truncated answer is asked for again over TCP.
- A forwarding rule does nothing in AWS until it is associated with a VPC.
- Two VPNs that share one transit gateway route table learn each other's routes. You gave each VPN a table that only the VPC propagates into; the data center and Azure stopped reaching each other, and both still reach the VPC.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Private zone | a zone answered only by its own cloud's resolver, for the networks it is linked to | Concepts for this lab |
| Inbound endpoint | addresses in your own subnets at which others can ask your private names | Concepts for this lab |
| Outbound endpoint | where forwarded queries leave your network from | Concepts for this lab |
| Resolver rule | AWS's object that names a domain and the target addresses its queries go to; it is associated with a VPC | Concepts for this lab |
| DNS forwarding ruleset | Azure's list of rules, a domain and its targets each, linked to virtual networks; the longest suffix wins | Concepts for this lab |
| Forwarding | one server sending a query to another server to resolve it | Concepts for this lab |
| Truncated response | an answer over the size limit, which tells the client to ask again over TCP | Concepts for this lab |
| Transit | traffic a transit gateway carries between two of its VPNs | Concepts for this lab |

## Verify

```console
labctl check cloud-multicloud-net-cloud-dns
```

## Security lens

- **A resolver endpoint is a door into every name.** Anyone allowed through `in-azure`'s security group can ask for any name `vpc-app`'s resolver knows. Allow only the forwarder's addresses or its dedicated subnet, never a whole network. On AWS, Resolver query logging records who asks what; here, `vrouter`'s Unbound logs under `/var/log/unbound-vpc-app*.log` show the same.
- **A rule is also a path for data.** DNS queries can carry data out (DNS tunneling). Forward only the domains you need, to targets you own, and watch the outbound endpoint's volume; Route 53 Resolver DNS Firewall can block domains for the queries a VPC's resolver handles.
- **Unplanned transit is an unreviewed connection.** Before Task 3, the data center and Azure could reach each other through AWS, and neither site's firewall policy covered it. After any new VPN or attachment, read what each one learns (`ip route show proto bgp` here, `get-transit-gateway-route-table-propagations` on AWS) before calling it done.

## Further consideration

1. Kestrel's data center also wants `app1.aws.kestrel.internal`. Should its DNS server forward to `in-azure`, or should the AWS side get a second inbound endpoint with its own security group? What does each choice say about who owns the door?
2. After Task 3, Kestrel decides the data center *should* reach Azure, but only `10.30.1.0/24`, and only through a firewall in `vpc-app`. Which tables would change, and which static routes would you add?

## Reference

- [AWS, *What is Route 53 VPC Resolver?*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/resolver.html): the resolver at VPC + 2, private hosted zones, inbound and outbound endpoints, rules (Concepts, Parts 1–2)
- [AWS, *Values that you specify when you create or edit inbound endpoints*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/resolver-forwarding-inbound-queries-values.html): a minimum of two addresses, two Availability Zones recommended, inbound TCP and UDP 53 in the security group (Concepts, Part 1)
- [AWS, *Forwarding outbound DNS queries to your network*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/resolver-forwarding-outbound-queries.html): outbound endpoints, forwarding rules and their association with VPCs (Part 2)
- [AWS, *How AWS Transit Gateway works*](https://docs.aws.amazon.com/vpc/latest/tgw/how-transit-gateways-work.html): one route table per attachment, propagation into many, routes in the associated table advertised to a VPN's customer gateway over BGP, the *Isolated VPCs* example, a subnet per Availability Zone (Concepts, Part 3, comparison)
- [Microsoft Learn, *Azure DNS Private Resolver overview*](https://learn.microsoft.com/en-us/azure/dns/dns-private-resolver-overview): inbound and outbound endpoints, dedicated delegated subnets of `/28` to `/24`, forwarding rulesets of up to 1,000 rules, the longest suffix match, the order private zones then rulesets (Concepts, Parts 1–2, comparison)
- [Microsoft Learn, *Azure DNS Private Resolver endpoints and rulesets*](https://learn.microsoft.com/en-us/azure/dns/private-resolver-endpoints-rulesets): the inbound endpoint resolves with Azure DNS and the private zones linked to its virtual network, a dynamic inbound address is the subnet's fifth (`.4`), an outbound endpoint has no address of its own, the longest match wins (Concepts, Parts 1–2)
- [Microsoft Learn, *What is IP address 168.63.129.16?*](https://learn.microsoft.com/en-us/azure/virtual-network/what-is-ip-address-168-63-129-16): the address of Azure's DNS for VMs (Concepts)
- [AWS, *Route 53 Resolver DNS Firewall*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/resolver-dns-firewall.html) and [*Resolver query logging*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/resolver-query-logs.html) (Security lens)
- [RFC 1034](https://www.rfc-editor.org/rfc/rfc1034.html) (P. Mockapetris, November 1987), §2.1 and §2.2: the single host file and why DNS is distributed (Introduction)
- [AWS What's New, *Amazon Route 53 Announces Amazon Route 53 Resolver, Simplifying DNS for Hybrid Cloud*](https://aws.amazon.com/about-aws/whats-new/2018/11/amazon-route-53-announces-resolver-with-support-for-dns-resolution-over-direct-connect-and-vpn/) (November 19, 2018): the launch and the problem it addressed (Introduction)
- [Azure blog, *Announcing Azure DNS Private Resolver general availability*](https://azure.microsoft.com/en-us/blog/announcing-azure-dns-private-resolver-general-availability/) (Sergio Figueiredo, October 18, 2022): general availability, no VM-based DNS servers (Introduction)
- [RFC 9499 §6](https://www.rfc-editor.org/rfc/rfc9499.html#section-6) (P. Hoffman, K. Fujiwara, March 2024): forwarding and forwarder defined (Concepts)
- [RFC 7766 §1](https://www.rfc-editor.org/rfc/rfc7766.html#section-1) (J. Dickinson et al., March 2016): TCP required for DNS, what blocking it causes (Concepts)
- [RFC 8900 §5.1](https://www.rfc-editor.org/rfc/rfc8900.html#section-5.1) (R. Bonica et al., September 2020): large DNS responses truncated, re-query over TCP (Concepts)
- [NLnet Labs, *unbound.conf*](https://unbound.docs.nlnetlabs.nl/en/latest/manpages/unbound.conf.html): `interface`, `outgoing-interface`, `access-control`, `forward-zone`, `local-zone` (Parts 1–2)
