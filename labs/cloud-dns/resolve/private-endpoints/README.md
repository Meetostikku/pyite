# Private endpoints: a service in your subnet, or a route to it

## Introduction

**What it is and the problem it solves.** The services a cloud provider runs, such as its monitoring
service or its object store, are normally reached at public addresses on the Internet. A virtual machine
(VM) in a private subnet with no way to the Internet, no internet gateway and no network address
translation (NAT) gateway, can't reach them, and a security team may want to
keep it that way. A **private endpoint** is a private way from a Virtual Private Cloud (VPC) to such a
service. Amazon Web Services (AWS) offers two kinds: an **interface endpoint** puts an address for the
service in your subnet and uses the Domain Name System (DNS) to point the service's usual name there; a
**gateway endpoint** changes no name and adds a route instead (AWS PrivateLink Guide, *Access AWS
services through AWS PrivateLink* and *Gateway endpoints*).

**Where it came from.** `cloud-dns-primer` tells the story of the cloud's resolver and private zones; this
lab's own story is two launches, two years apart. The gateway endpoint came first. Jeff Barr announced
the VPC endpoint for Amazon S3 on May 11, 2015, for the problem this lab starts from: until then, to reach
public resources from a VPC "you had to use an Internet Gateway, and potentially manage some NAT
instances". The design left names alone: S3's public names "will continue to work as expected. The
Endpoint simply changes the way in which the requests are routed" ([Jeff Barr, AWS News Blog, 2015](https://aws.amazon.com/blogs/aws/new-vpc-endpoint-for-amazon-s3/)).
That is Part 2's route to a prefix list.

AWS PrivateLink followed on November 8, 2017. Colm MacCárthaigh, Senior
Engineer for Amazon VPC, explained the difference in a guest post: the older endpoints are "very much like
connecting a virtual cable between your VPC and the AWS service", but "the endpoint remains outside of
your VPC". PrivateLink endpoints are created inside it, as network interfaces with addresses from your
subnets, so security groups can manage access to them and they can be reached from your premises over
Direct Connect ([AWS News Blog, 2017](https://aws.amazon.com/blogs/aws/new-aws-privatelink-endpoints-kinesis-ec2-systems-manager-and-elb-apis-in-your-vpc/)).
The cost of being inside is a name problem, which the same post solves the way Part 1 does: because the
endpoints use addresses from your VPC, VPC Private DNS can "over-ride DNS for the AWS service DNS name".

**Where this lab fits.** This is the fifth lab of the `resolve` series in the `cloud-dns` module, after
`cloud-dns-resolve-inbound-endpoint`. It uses the private zones of `cloud-dns-resolve-vpc-resolver` more
than the forwarding of the labs between. The next lab, `cloud-dns-resolve-query-logging`, turns on the
resolver's query logs.

## Before you start

- `cloud-dns-resolve-inbound-endpoint`: inbound endpoints and conditional forwarders. This lab starts where it ended, with forwarding both ways between `vpc-app` and the data center. Nothing here depends on the forwarding; the private zones of `cloud-dns-resolve-vpc-resolver` matter more: zones that answer only inside the VPCs they are associated with.
- `cloud-dns-primer`, Part 5: interface and gateway endpoints in all three clouds.
- `cloud-foundations`: a VPC's route table, longest prefix match, stateful security groups, and why a private subnet has no way to the Internet.

## Scenario

Kestrel Water's billing application on `app1` has two new jobs: send its metrics to the cloud's monitoring service, and read meter files from the cloud's object store. Both are services the provider runs, and both are normally reached at public addresses on the Internet. `vpc-app` has no way there: no internet gateway and no NAT gateway, only a route to the data center through the transit gateway.

Kestrel's security team wants to keep it that way.

You give `app1` a private way to each service, the two ways AWS offers. For the monitoring service, an **interface endpoint**: an address in your own subnet that stands in front of the service, plus a private zone in DNS that makes the service's usual name point there. For the object store, a **gateway endpoint**: no address and no name change, only a route in your route table. At the end you can say which of the two changes DNS and which changes routing, and why that decides who else can use them.

The billing VM sits in one subnet of the VPC, behind the VPC's router. A second subnet, set aside for endpoints, is empty when you start. One node stands in for both provider services. It has two links to the VPC's router: the first takes the interface endpoint's address in the endpoint subnet, and the second is the provider's own path, which the gateway endpoint's route uses. The data center, across the transit gateway and the virtual private network (VPN), asks its own DNS server and shows you what someone outside the VPC gets. The table gives every node.

| Node | Role | Addresses |
|---|---|---|
| `ctl` | you: OpenTofu in `/root/cloud`, `cloud-show` | `10.250.0.10` |
| `api` | the cloud's Application Programming Interface (API): moto, a mock of the real API that stores objects, and `cloudsync`, which builds the lab's network from them | `10.250.0.5` |
| `vra`, `app1` | `vpc-app`'s router and its VM | `vpc-app` `10.20.0.0/16`; `app1` `10.20.1.10` in subnet `app`, route table `rt-app` |
| `rsa` | `vpc-app`'s resolver | `10.20.0.2`, `169.254.169.253` |
| `svc` | the lab's stand-in for two provider services, "hello from svc" on port 80 | monitoring `198.18.20.10`, object store `198.18.10.10` (this lab's values, on `lo`); `eth1` takes the interface endpoint's address in subnet `endpoints` `10.20.4.0/24`; `eth2` `10.255.9.1`, the provider's path to the object store |
| `pubdns` | the Internet's DNS: `monitoring.us-east-1.amazonaws.com` `198.18.20.10`, `s3.us-east-1.amazonaws.com` `198.18.10.10` | `203.0.113.53`, `10.250.0.53` |
| `hub`, `onprem1`, `lan1`, `dcdns` | the transit gateway, the data center's router, a server and DNS server there | `lan1` `192.168.10.10`, `dcdns` `192.168.20.53` |
| `vrb`, `db1`, `rsb`, `inet` | `vpc-data` and the Internet; idle here | |

The real services speak Hypertext Transfer Protocol Secure (HTTPS) on port 443. The lab's stand-in speaks plain Hypertext Transfer Protocol (HTTP) on port 80, so you can read what comes back; everything about addresses, names and routes is the same.

## Concepts for this lab

**A service at a public name.** Most AWS services have a public endpoint per region, named `<service>.<region>.amazonaws.com`: the monitoring service Amazon CloudWatch in `us-east-2` is `https://monitoring.us-east-2.amazonaws.com` (AWS PrivateLink Guide, *Access AWS services through AWS PrivateLink*). The name resolves to public addresses.

A VM in a public subnet reaches them through the VPC's internet gateway, one in a private subnet through a NAT gateway and then the internet gateway. The traffic stays inside AWS's network either way, but it needs that path (same page). `vpc-app` has neither.

**Two kinds of VPC endpoint.** A VPC endpoint is a private way from your VPC to a service. The two kinds work at different layers:

| | Interface endpoint | Gateway endpoint |
|---|---|---|
| What it adds | a network interface with an address from your subnet, one per subnet you choose | a route in each route table you choose |
| Built on | AWS PrivateLink | not PrivateLink |
| Which services | many AWS services, and services others publish | only Amazon S3 and DynamoDB |
| What changes for the VM | the service's name, through private DNS (explained below) | the path to the service's public addresses |
| Example here | the monitoring service, `com.amazonaws.us-east-1.monitoring` | the object store, `com.amazonaws.us-east-1.s3` |

(AWS PrivateLink Guide, *Access AWS services through AWS PrivateLink* and *Gateway endpoints*.) The service name in the API is `com.amazonaws.<region>.<service>` (Terraform AWS provider, *aws_vpc_endpoint*).

**Outside the VPC or inside it.** The gateway endpoint, the older kind (2015), leaves names alone: it "simply changes the way in which the requests are routed"
([Jeff Barr, AWS News Blog, 2015](https://aws.amazon.com/blogs/aws/new-vpc-endpoint-for-amazon-s3/)). It stays outside your VPC. PrivateLink endpoints (2017) are network interfaces inside it, so security groups can manage access to them and your premises can reach them, but their new addresses bring a name problem, which private DNS solves
([AWS News Blog, 2017](https://aws.amazon.com/blogs/aws/new-aws-privatelink-endpoints-kinesis-ec2-systems-manager-and-elb-apis-in-your-vpc/)). The Introduction tells the story of both launches.

**An interface endpoint is an address in your subnet.** For each subnet you name, AWS creates an **endpoint network interface** and gives it a private address from that subnet's range; you can see it in your account but not manage it, and its address doesn't change for the endpoint's life (AWS PrivateLink Guide, *Access an AWS service using an interface VPC endpoint* and *Access AWS services through AWS PrivateLink*).

You may name one subnet per availability zone. Traffic you send to that address is carried to the service privately.

The interface has a security group like a VM: it must allow what your VMs send, for example inbound HTTPS, which is Transmission Control Protocol (TCP) port 443. If you name none, the VPC's default group is used (same pages).

One more trait you'd trip over: interface endpoints don't answer `ping`.

**Private DNS points the usual name there.** An address alone helps only applications you change. With **private DNS** on, and with DNS hostnames and DNS resolution both on for the VPC, AWS creates a hidden private hosted zone holding the service's default name, answering with the endpoint interfaces' addresses (AWS PrivateLink Guide, *Access AWS services through AWS PrivateLink*).

Software that calls `monitoring.us-east-1.amazonaws.com` keeps that name and now goes to the endpoint. It is the private zone of `cloud-dns-resolve-vpc-resolver` again, made for you: it answers only inside the VPC.

The VPC's resolver can't be used from outside, so the data center reaches an endpoint by name only through Resolver endpoints and rules (same page).

**A gateway endpoint is a route.** A **prefix list** is a named set of address ranges; AWS keeps one per service and region, and its identifier looks like `pl-…`.

When you create a gateway endpoint you pick route tables, and AWS adds the same route to each: destination the service's prefix list, target the endpoint. You can't change or delete that route except by removing the table from the endpoint (AWS PrivateLink Guide, *Gateway endpoints*).

The service's name and addresses stay public; instances use the public endpoint, and their security groups must allow that traffic. Only subnets whose route table has the route use the endpoint.

Because the routing follows the longest prefix match, the endpoint's route wins over a `0.0.0.0/0` route to an internet gateway for that service in the same region (same page).

**What a gateway endpoint can't do.** A gateway endpoint works only from inside its VPC. Resources on the other side of a virtual private network (VPN), a VPC peering connection, a transit gateway or Direct Connect can't use it (AWS PrivateLink Guide, *Gateway endpoints for Amazon S3*).

An interface endpoint is an address like any other, so the data center can reach it over the VPN. Gateway endpoints cost nothing extra; interface endpoints are billed per hour per zone and per gigabyte (same pages).

**How the lab builds it.** moto stores the endpoints, and a lab patch makes it give an interface endpoint's network interface an address *in* its subnet, which it picks itself. `cloudsync` then works out the rest.

For `monitoring-if` it puts that address on `svc eth1`, routes it from `vra`, and translates what arrives there to the service at `198.18.20.10`; with private DNS on, `rsa` answers the service's name with the address, in `vpc-app`'s view only.

For `s3-gw` it adds a route on `vra` for each subnet whose table is on the endpoint, to `10.255.9.1`, the provider's path.

moto's S3 prefix list holds AWS's real ranges, which mean nothing in the lab, so the lab's map puts this lab's range, `198.18.10.0/24`, in their place.

## Part 1 — An interface endpoint with private DNS

**Why.** `app1` has the name of the monitoring service, but the address behind it is one it has no route to. You could open a path to the Internet, which the security team won't allow, or bring the service into the VPC.

First see the problem:

```bash on:app1
dig +short monitoring.us-east-1.amazonaws.com A
curl -s -m 5 http://monitoring.us-east-1.amazonaws.com/ || echo "no answer"
```

```text
198.18.20.10
no answer
```

The resolver gives the public answer from `pubdns`. `rt-app` has routes only for the VPC itself and the data center, so the request goes nowhere.

**How.** Two resources go into a new file, `/root/cloud/endpoints.tf`:

| Resource and argument | What it says |
|---|---|
| `aws_security_group` `endpoints`, `name = "endpoints"`, `vpc_id` | a group for the endpoint's network interface |
| `ingress` with `from_port = 80`, `to_port = 80`, `protocol = "tcp"` | the service's port: 443 in AWS, 80 for the lab's stand-in; `description` says so |
| `cidr_blocks = [aws_vpc.app.cidr_block]` | from anywhere in `vpc-app` (`10.20.0.0/16`), read from the VPC resource instead of typed again |
| `aws_vpc_endpoint` `monitoring`, `vpc_id` | the endpoint, in `vpc-app` |
| `service_name = "com.amazonaws.us-east-1.monitoring"` | which service |
| `vpc_endpoint_type = "Interface"` | the provider's default is `Gateway`, so an interface endpoint must say so |
| `subnet_ids = [aws_subnet.endpoints.id]` | one network interface, in subnet `endpoints` (zone a) |
| `security_group_ids` | the group above |
| `private_dns_enabled = true` | the hidden private zone for the service's name; the provider's default is `false` |
| `tags = { Name = "monitoring-if" }` | the name the lab's map knows the endpoint by |

The arguments and defaults are the provider's (Terraform AWS provider, *aws_vpc_endpoint*). There is no `ip` argument: AWS, and moto here, pick the address. `vpc-app` already has both DNS attributes on (`cloud-show vpc` on `ctl` shows them), which private DNS needs.

```show
title: "One name, an address in your subnet"
text: "Step through app1 reaching the monitoring service before the interface endpoint, then with it."
simplifies: "The resolver, the VPC router and the endpoint are one box each; the provider's carriage from the endpoint to the service is one link. The endpoint's address is shown as 10.20.4.x: moto picks the last part."
stage:
  nodes:
    app1: {at: [60, 180], kind: host, label: "app1 10.20.1.10"}
    rsa: {at: [300, 30], kind: server, label: "vpc-app resolver"}
    vra: {at: [300, 180], kind: router, label: "vra: rt-app"}
    eni: {at: [580, 180], kind: host, label: "endpoint 10.20.4.x"}
    mon: {at: [860, 180], kind: cloud, label: "monitoring 198.18.20.10"}
  links: [app1-rsa, app1-vra, vra-eni, eni-mon]
tables:
  "monitoring.us-east-1.amazonaws.com in vpc-app":
    columns: [answer, from]
    rows:
      - ["198.18.20.10", "the public DNS"]
simulate:
  - caption: "Before Task 1: app1 looks the name up and gets the public address. rt-app has no route for 198.18.20.10, so the request dies at the VPC router."
    send: [{from: app1, to: rsa, label: "A monitoring…?"}, {path: [app1, vra, eni], label: "TCP 80 to .20.10", color: "#c92a2a", drop: "no route", at: 0.9}]
  - caption: "tofu apply creates the endpoint. AWS gives its network interface an address from subnet endpoints and, with private DNS, a hidden private zone for the service's name."
    tables: {"monitoring.us-east-1.amazonaws.com in vpc-app": {set: [["10.20.4.x", "the hidden private zone"]]}}
    ports: {eni:vra: {text: "SG endpoints: TCP 80", tone: ok}}
  - caption: "app1 asks again. The resolver now answers from the private zone: the endpoint's address, inside the VPC."
    send: [{from: app1, to: rsa, label: "A monitoring…?"}, {from: rsa, to: app1, label: "10.20.4.x", color: "#2b8a3e", at: 0.8}]
  - caption: "app1 connects to 10.20.4.x, an address in its own VPC, which the VPC's local route covers. The endpoint carries the request to the service and the answer back."
    send: [{path: [app1, vra, eni, mon], label: "GET /"}, {path: [mon, eni, vra, app1], label: "hello from svc", color: "#2b8a3e", at: 1.6}]
```

**Predict.** After Task 1, `app1` gets an address in `10.20.4.0/24` for the monitoring service's name. What does `lan1` in the data center get for the same name, from `dcdns`?

**Task 1.** On `ctl`, write `/root/cloud/endpoints.tf` with the security group `endpoints` and an interface endpoint for the monitoring service in subnet `endpoints`, with private DNS, then apply.

```bash on:ctl
cat > /root/cloud/endpoints.tf <<'TF'
resource "aws_security_group" "endpoints" {
  name   = "endpoints"
  vpc_id = aws_vpc.app.id
  ingress {
    description = "service port: HTTPS 443 in AWS, plain HTTP 80 on the lab stand-in"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = [aws_vpc.app.cidr_block]
  }
}

# The monitoring service at an address in your subnet; with private DNS its usual name points here, in this VPC
resource "aws_vpc_endpoint" "monitoring" {
  vpc_id              = aws_vpc.app.id
  service_name        = "com.amazonaws.us-east-1.monitoring"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [aws_subnet.endpoints.id]
  security_group_ids  = [aws_security_group.endpoints.id]
  private_dns_enabled = true
  tags                = { Name = "monitoring-if" }
}
TF
cd /root/cloud && tofu apply
```

Type `yes` to the plan of two resources to add. Then see what the API made:

```bash on:ctl
cloud-show dns | grep "vpc endpoint"
tofu state show aws_vpc_endpoint.monitoring | grep -E 'network_interface_ids|dns_name|private_dns'
```

The first line reads `vpc endpoint vpce-… interface com.amazonaws.us-east-1.monitoring in vpc-app, private DNS true`. The state shows one network interface (`eni-…`) and the endpoint's own DNS names under `dns_entry`. Now from `app1`, the same two commands as before:

```bash on:app1
dig +short monitoring.us-east-1.amazonaws.com A
curl -s -m 5 http://monitoring.us-east-1.amazonaws.com/
```

The name now answers one address in `10.20.4.0/24`, and `curl` prints `hello from svc`. If the old answer comes back, wait a few seconds for `cloudsync`. Then ask from the data center:

```bash on:lan1
dig +short monitoring.us-east-1.amazonaws.com A
```

```text
198.18.20.10
```

On `svc`, `tail -n 10 /var/log/cloudsync.log` shows the endpoint's address going onto `eth1` and the translation to `198.18.20.10`; on `rsa`, the same log shows the name added to `vpc-app`'s view.

### What happened

The endpoint changed two things, and you can see both. In routing, `vpc-app` gained an address in its own range, so the VPC's local route already reaches it: no new route was needed, which is the point.

In DNS, the service's public name now answers that address inside `vpc-app`, because private DNS made a private zone for it, associated with this VPC only. `curl` used the same name as before and never knew.

The answer to the Predict: `lan1` still gets the public address, `198.18.20.10`. `dcdns` forwards only `corp.example` names to NSD and `cloud.corp.example` to the cloud; everything else, `amazonaws.com` included, goes to the Internet's DNS, which knows nothing of the hidden zone.

And with the public address, `lan1` would try the Internet path. For the data center to use the endpoint by name, `dcdns` would need a forward zone for that one name to the inbound endpoint of the last lab, whose answers come from `vpc-app`'s view.

The security group is the endpoint's own firewall. It lets in TCP 80 from `10.20.0.0/16`, so any VM in the VPC can use the endpoint; it has no outbound rule, and the replies still leave because security groups are stateful.

```show
title: "Traffic into the endpoint, live"
text: "Live. Run curl http://monitoring.us-east-1.amazonaws.com/ on app1, or the test Task 1: app1 reaches the monitoring service by its name: the request reaches svc's eth1 at the endpoint's address in 10.20.4.0/24, and the answer leaves from it."
live:
  link: svc:eth1
  filter: tcp port 80
  label: HTTP to the endpoint
  color: "#1c7ed6"
  after: 1
```

<details class="deeper"><summary>Going deeper: the endpoint's own names, and why they don't help the data center</summary>

AWS gives every interface endpoint names of its own besides the service's default name: one Regional name, `<endpoint id>.<service id>.<region>.vpce.amazonaws.com`, and one zonal name per Availability Zone with the zone's name added to the endpoint id. `tofu state show` lists them under `dns_entry`. With two or more zones, the service's default name answers a healthy interface's address, chosen round robin; a zonal name keeps traffic in one zone (AWS PrivateLink Guide, *Access AWS services through AWS PrivateLink*).

Those records are public: anyone can resolve them. AWS's point is that the answer is the private address of the endpoint's interface, which is useless without a path into the VPC (same page). So `lan1` could ask the Internet's DNS for the `vpce` name and get `10.20.4.x`; over the VPN it could even connect, if the security group let it in.

What `lan1` can't do is resolve the *default* name to the endpoint: the hidden zone answers only inside `vpc-app`, and that is why the hybrid design forwards the name to an inbound endpoint.

The primer's Part 6 shows the larger form: one set of endpoints in a hub VPC, private DNS off, and a private zone of your own shared to every spoke.

</details>

```quiz
question: "You forget private_dns_enabled (the provider's default is false) and apply. What does app1 get?"
choices:
  - text: "The public address for the service's name, and no answer from curl; the endpoint works only if you address it directly"
    correct: true
    why: "Without private DNS there is no hidden zone, so the name still resolves to the public address app1 can't reach. The endpoint's own address, or its own vpce DNS names, still work."
  - text: "The endpoint's address: private DNS is always on for AWS services"
    why: "The AWS console selects it by default for AWS services, but the OpenTofu provider defaults to false, so the code must set it."
  - text: "NXDOMAIN for the service's name"
    why: "No private zone exists for the name, so the resolver answers from public DNS as before."
```

```quiz
question: "lan1 connects straight to the endpoint's address, 10.20.4.x, over the VPN, with curl. Its route works. What stops it?"
choices:
  - text: "The security group endpoints: it lets in TCP 80 only from 10.20.0.0/16, and lan1 is 192.168.10.10"
    correct: true
    why: "The endpoint's interface filters like a VM's. To serve the data center, its group would also have to allow the data center's range."
  - text: "Nothing: an interface endpoint takes traffic from anywhere that can route to it"
    why: "It takes traffic its security group allows. Routing is half the path; the group is the other half."
  - text: "Interface endpoints never accept traffic from outside their VPC"
    why: "They do, over a VPN, peering or a transit gateway: that is what sets them apart from gateway endpoints. The group decides who."
```

## Part 2 — A gateway endpoint for the object store

**Why.** `app1` also needs the object store, at `s3.us-east-1.amazonaws.com`. It has the same problem: the name answers `198.18.10.10`, a public address with no route. For S3 there is a second way that changes nothing in DNS and costs nothing extra.

```bash on:app1
dig +short s3.us-east-1.amazonaws.com A
curl -s -m 5 http://s3.us-east-1.amazonaws.com/ || echo "no answer"
```

```text
198.18.10.10
no answer
```

**How.** One resource, in a new file beside it, `endpoints-s3.tf`:

| Argument | What it says |
|---|---|
| `aws_vpc_endpoint` `s3`, `vpc_id` | a gateway endpoint in `vpc-app` |
| `service_name = "com.amazonaws.us-east-1.s3"` | the object store in `us-east-1`; the prefix list is the one for this service and region |
| `vpc_endpoint_type = "Gateway"` | the provider's default, written out so the code reads plainly |
| `route_table_ids = [aws_route_table.app.id]` | the route tables to add the route to: `rt-app`, which subnets `app`, `res-a`, `res-b` and `endpoints` use. Only gateway endpoints take this argument |
| `tags = { Name = "s3-gw" }` | the name the lab's map knows it by |

No subnets, no security group, no private DNS: a gateway endpoint has no network interface to put them on (Terraform AWS provider, *aws_vpc_endpoint*; AWS PrivateLink Guide, *Gateway endpoints*). What it has instead, in its state after `apply`, is `prefix_list_id`, the prefix list its route points at.

```show
title: "Same name, same address, a new route"
text: "Step through app1 reaching the object store before the gateway endpoint, then with it, and lan1 trying the same."
simplifies: "The provider's path to the object store is one link from the VPC router; the prefix list is one row. In this lab the list holds 198.18.10.0/24, this lab's value."
stage:
  nodes:
    app1: {at: [60, 160], kind: host, label: "app1 10.20.1.10"}
    vra: {at: [330, 160], kind: router, label: "vra: rt-app"}
    s3: {at: [620, 40], kind: cloud, label: "S3 198.18.10.10"}
    hub: {at: [620, 280], kind: router, label: "hub: transit gateway"}
    lan1: {at: [880, 280], kind: host, label: "lan1"}
  links: [app1-vra, vra-s3, vra-hub, {hub-lan1: VPN}]
tables:
  "rt-app":
    columns: [destination, target]
    rows:
      - ["10.20.0.0/16", local]
      - ["192.168.0.0/16", tgw]
simulate:
  - caption: "Before Task 2: the name answers 198.18.10.10 as it always did. No route in rt-app matches it, so the VPC router drops the request."
    send: [{path: [app1, vra, s3], label: "GET / to 198.18.10.10", color: "#c92a2a", drop: "no route"}]
  - caption: "tofu apply creates the gateway endpoint on rt-app. AWS adds one route: the S3 prefix list, to the endpoint. DNS is not touched."
    tables: {"rt-app": {set: [["pl-… (S3)", "vpce-…"]]}}
  - caption: "The same request, to the same address, now matches the prefix-list route and goes to the object store on the provider's own path."
    send: [{path: [app1, vra, s3], label: "GET /"}, {path: [s3, vra, app1], label: "hello from svc", color: "#2b8a3e", at: 1.4}]
  - caption: "From the data center, through the transit gateway, the endpoint can't be used: a gateway endpoint serves only its own VPC's route tables."
    send: [{path: [lan1, hub, vra, s3], label: "GET / from lan1", color: "#c92a2a", drop: "not for transit"}]
```

**Predict.** After Task 2, what will `dig +short s3.us-east-1.amazonaws.com` answer on `app1`: the same `198.18.10.10`, or an address in `vpc-app`?

**Task 2.** On `ctl`, add a gateway endpoint for the object store on route table `rt-app` in `/root/cloud/endpoints-s3.tf`, and apply.

```bash on:ctl
cat > /root/cloud/endpoints-s3.tf <<'TF'
# No address and no DNS change: a route in rt-app to the object store's prefix list, through the endpoint
resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.app.id
  service_name      = "com.amazonaws.us-east-1.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [aws_route_table.app.id]
  tags              = { Name = "s3-gw" }
}
TF
cd /root/cloud && tofu apply
tofu state show aws_vpc_endpoint.s3 | grep -E 'prefix_list_id|route_table_ids' -A1
```

Type `yes` to the plan of one resource to add. The state shows `prefix_list_id = "pl-…"` and `rt-app`'s identifier under `route_table_ids`. Then try `app1` again:

```bash on:app1
dig +short s3.us-east-1.amazonaws.com A
curl -s -m 5 http://s3.us-east-1.amazonaws.com/
```

```text
198.18.10.10
hello from svc
```

On `vra`, `tail -n 10 /var/log/cloudsync.log` shows the route `cloudsync` added for `rt-app`'s subnets: `198.18.10.0/24` via `10.255.9.1`.

### What happened

The answer to the Predict: the same `198.18.10.10`. A gateway endpoint never touches DNS; the name and the address are the service's public ones. What changed is `rt-app`: a route whose destination is the S3 prefix list and whose target is the endpoint.

AWS added it because you named the table, and it will remove it only when the table leaves the endpoint or the endpoint is deleted (AWS PrivateLink Guide, *Gateway endpoints*). A subnet on another route table would still have no way to the object store, which is how you choose which subnets may use it.

In a VPC that also has a route `0.0.0.0/0` to an internet gateway, both routes match `198.18.10.10`, and the longest prefix wins: the prefix-list route is more specific, so S3 traffic in the same region takes the endpoint and everything else keeps going to the internet gateway (same page).

Two consequences are worth keeping. A route to S3 in *another* region doesn't match, since prefix lists are per region. And because the instance still talks to the service's public addresses, its security group and network access control lists must allow traffic to them; a security group rule can name the prefix list itself (same page).

```quiz
question: "After Task 2, what does app1's dig for s3.us-east-1.amazonaws.com tell you about whether the gateway endpoint is in use?"
choices:
  - text: "Nothing: the answer is the public address with or without the endpoint; only the route table shows it"
    correct: true
    why: "A gateway endpoint changes routing, not names. Check rt-app, or on vra, the route for 198.18.10.0/24."
  - text: "An address in 10.20.0.0/16 means it is in use"
    why: "That would be an interface endpoint with private DNS. The gateway endpoint never changes the answer."
  - text: "A CNAME to a vpce name means it is in use"
    why: "A gateway endpoint touches no DNS at all: no record, no CNAME, no zone."
```

The last step of the card is the one that bites hybrid designs. `lan1`'s request would reach `vra` through the transit gateway, but AWS says resources on the other side of a VPN or a transit gateway can't use a gateway endpoint (AWS PrivateLink Guide, *Gateway endpoints for Amazon S3*).

For the data center, S3 needs an interface endpoint, the kind of Part 1. AWS even documents running both: an interface endpoint for S3 with private DNS answered only through the inbound Resolver endpoint, so the data center uses the interface endpoint and the VPC uses the free gateway endpoint (same page).

```quiz
question: "Kestrel adds a second subnet, batch, on its own route table rt-batch, and leaves the endpoint as Task 2 made it. What happens when a VM in batch asks for s3.us-east-1.amazonaws.com and connects?"
choices:
  - text: "It gets 198.18.10.10 and has no way there: rt-batch has no prefix-list route"
    correct: true
    why: "DNS is the same for every subnet; the gateway endpoint's route exists only in the route tables you name, and rt-batch is not one of them."
  - text: "It reaches the object store, because the endpoint belongs to the whole VPC"
    why: "The endpoint is in the VPC, but its route is added only to the route tables you choose."
  - text: "Its DNS answer is an address in the VPC"
    why: "A gateway endpoint changes no name; that is what an interface endpoint with private DNS does."
```

## Three clouds compared

| | AWS | Azure | Google Cloud | This lab |
|---|---|---|---|---|
| A service at an address in your subnet | interface endpoint (AWS PrivateLink): a network interface per subnet, one per zone | private endpoint: a network interface with a private address for the resource | Private Service Connect endpoint: an internal address in your VPC network, made by a forwarding rule | `monitoring-if`, `10.20.4.x` on `svc eth1` |
| How the usual name points there | private DNS: a hidden private hosted zone for the service's default name | the public name is a canonical name (CNAME) record pointing to a `privatelink` zone (for example `privatelink.blob.core.windows.net`); a private DNS zone linked to the VNet holds the private address | records in a `p.googleapis.com` private zone; for the default names, a private zone you create with an A record to the endpoint | the name answered by `rsa` in `vpc-app`'s view |
| A service reached by a route, name unchanged | gateway endpoint, S3 and DynamoDB only: a prefix-list route in the route tables you choose | service endpoint, per subnet: names keep resolving to public addresses, the effective route has next hop `VirtualNetworkServiceEndpoint`, and the source becomes the VM's private address | Private Google Access, per subnet: VMs without external addresses reach the public addresses of Google APIs | `s3-gw`, `198.18.10.0/24` via `10.255.9.1` on `vra` |
| From the data center | interface endpoint: yes, by address; gateway endpoint: no | private endpoint: yes, with a DNS forwarder; service endpoint: no | Private Service Connect for Google APIs: yes, with a route advertisement and an inbound server policy | `lan1` gets the public answer |
| Cost | gateway free; interface per hour per zone and per gigabyte | private endpoint: per hour, and per gigabyte processed in each direction | Private Service Connect endpoint: per hour; consumer data processing per gibibyte | nothing: moto bills no one |

## Summary

- Provider services normally answer at public addresses, so a VPC without an internet or NAT gateway cannot reach them until it has a VPC endpoint.
- An interface endpoint is a network interface with an address in your subnet, filtered by a security group.
- Private DNS adds a hidden private zone, so the service's usual name leads to the endpoint, but only inside that VPC.
- You gave the VM the monitoring service this way without changing its software, while the data center still got the public address for the same name.
- A gateway endpoint changes no name and has no address: it adds a route to the service's prefix list in the route tables you choose.
- You gave the VM the object store this way, and its name kept resolving to the same public address before and after.
- A data center can reach an interface endpoint over a VPN, given the security group and the name, but it can never use a gateway endpoint.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| VPC endpoint | a private way from your VPC to a service | Concepts for this lab |
| Interface endpoint | a network interface in your subnet, built on AWS PrivateLink, that stands in front of a service | Concepts for this lab |
| Gateway endpoint | a route to a service in the route tables you choose, for Amazon S3 and DynamoDB only | Concepts for this lab |
| Private DNS | the option that points the service's usual name at the interface endpoint inside the VPC | Concepts for this lab |
| Hidden private hosted zone | the zone AWS creates for private DNS, holding the service's default name | Concepts for this lab |
| Prefix list | a named set of address ranges; AWS keeps one per service and region | Concepts for this lab |
| Regional and zonal names | an interface endpoint's own public DNS names, which answer its private addresses | Part 1 |
| Endpoint policy | the policy that says what an endpoint's path may reach; full access by default | Security lens |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check cloud-dns-resolve-private-endpoints
```

## Security lens

- **An endpoint is not a policy.** The endpoint gives a private path; it doesn't decide which buckets or accounts that path can reach. AWS endpoints take an endpoint policy (full access by default), and S3 bucket policies can require a given endpoint or VPC (AWS PrivateLink Guide, *Gateway endpoints for Amazon S3*). This lab's stand-in has no policies; in production, write both, or the private path leads anywhere the service does.
- **Keep the endpoint's security group narrow.** Task 1 allows the whole VPC on the service's port. If only `app1`'s subnet should send metrics, allow `10.20.1.0/24` instead.
- **Watch the source address change.** With a gateway endpoint, S3 sees the VM's private address instead of a public one, and AWS notes that the switch drops open TCP connections; conditions on `aws:SourceIp` don't work over an endpoint, and `aws:VpcSourceIp` does (same page). Check existing bucket policies before adding one.
- **Private DNS answers only inside.** A data center that resolves the service's name publicly will send that traffic toward the Internet, perhaps through a proxy that logs or blocks it. Decide on purpose which path the data center should take, and forward the name to the inbound endpoint if it should be private.

## Further consideration

1. Task 1 put the interface endpoint in one subnet, in zone a. What happens to `app1`'s metrics if zone a fails, and what would you add? AWS's advice is at least two zones per endpoint.
2. Kestrel could have used an interface endpoint for S3 too. When would you pay for one instead of the free gateway endpoint, and when would you run both?
3. `lan1` gets the public answer for the monitoring service. Write the forward zone `dcdns` would need for the data center to use the interface endpoint, and say what it would break if the endpoint were later deleted.
4. The gateway endpoint's route sends all of S3's range in the region to the endpoint. What does that mean for a VM that must reach a bucket owned by another company, and how would an endpoint policy change the answer?

## Reference

- [Azure, *Azure Private Link pricing*](https://azure.microsoft.com/en-us/pricing/details/private-link/): private endpoint billed per hour and per GB processed, inbound and outbound (comparison)
- [Google Cloud, *VPC pricing*, Private Service Connect](https://cloud.google.com/vpc/pricing): endpoint per hour, consumer data processing per GiB (comparison)
- [AWS PrivateLink Guide, *Access AWS services through AWS PrivateLink*](https://docs.aws.amazon.com/vpc/latest/privatelink/privatelink-access-aws-services.html): public regional endpoints (`monitoring.us-east-2.amazonaws.com`), internet gateway or NAT gateway without an endpoint, interface endpoints and their addresses, regional and zonal names, private DNS and the hidden private hosted zone, DNS hostnames and resolution, the resolver not usable from outside, one subnet per zone (Introduction, Concepts, Part 1)
- [AWS PrivateLink Guide, *Access an AWS service using an interface VPC endpoint*](https://docs.aws.amazon.com/vpc/latest/privatelink/create-interface-endpoint.html): requester-managed interfaces, security group for the expected traffic (inbound HTTPS), the default group if none, no `ping` (Concepts, Part 1)
- [AWS PrivateLink Guide, *Gateway endpoints*](https://docs.aws.amazon.com/vpc/latest/privatelink/gateway-endpoints.html): S3 and DynamoDB, not PrivateLink, no extra charge, the prefix-list route and its rules, longest prefix match, per-region prefix lists, security groups and network ACLs (Introduction, Concepts, Part 2)
- [AWS PrivateLink Guide, *Gateway endpoints for Amazon S3*](https://docs.aws.amazon.com/vpc/latest/privatelink/vpc-endpoints-s3.html): no access from on-premises, peered VPCs in other regions or through a transit gateway; interface endpoint plus gateway endpoint with private DNS only for the inbound Resolver endpoint; endpoint and bucket policies; `aws:VpcSourceIp`; source addresses switch and connections drop (Concepts, Part 2, Security lens)
- [Terraform AWS provider, *aws_vpc_endpoint*](https://github.com/hashicorp/terraform-provider-aws/blob/main/website/docs/r/vpc_endpoint.html.markdown): `service_name`, `vpc_endpoint_type` (default `Gateway`), `subnet_ids`, `security_group_ids` (the VPC's default group if omitted), `private_dns_enabled` (default `false`), `route_table_ids`, `prefix_list_id`, `network_interface_ids`, `dns_entry` (Parts 1 and 2)
- [Amazon VPC User Guide, *Control traffic to your AWS resources using security groups*](https://docs.aws.amazon.com/vpc/latest/userguide/vpc-security-groups.html): security groups are stateful (Part 1)
- [Microsoft Learn, *Azure Private Endpoint private DNS zone values*](https://learn.microsoft.com/en-us/azure/private-link/private-endpoint-dns): the CNAME to a `privatelink` zone, private DNS zones linked to a VNet, `privatelink.blob.core.windows.net` (comparison)
- [Microsoft Learn, *Azure virtual network service endpoints*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-network-service-endpoints-overview): per subnet, DNS unchanged, `VirtualNetworkServiceEndpoint` routes, the private source address, not for on-premises traffic (comparison)
- [Google Cloud, *Private Service Connect*](https://docs.cloud.google.com/vpc/docs/private-service-connect): endpoints are internal addresses made by forwarding rules, on-premises access to Google APIs (comparison); [*Access Google APIs through endpoints*](https://docs.cloud.google.com/vpc/docs/configure-private-service-connect-apis): the `p.googleapis.com` private zone, a zone of your own for the default names, route advertisement and inbound server policy for other networks (comparison)
- [Google Cloud, *Private Google Access*](https://docs.cloud.google.com/vpc/docs/private-google-access): VMs with internal addresses only reach Google APIs' external addresses, per subnet (comparison)
- [Jeff Barr, *New – VPC Endpoint for Amazon S3*, AWS News Blog, May 11, 2015](https://aws.amazon.com/blogs/aws/new-vpc-endpoint-for-amazon-s3/): internet gateway and NAT instances before, names unchanged, routing changed (Concepts, Introduction)
- [Colm MacCárthaigh (guest post), *New – AWS PrivateLink for AWS Services*, AWS News Blog, November 8, 2017](https://aws.amazon.com/blogs/aws/new-aws-privatelink-endpoints-kinesis-ec2-systems-manager-and-elb-apis-in-your-vpc/): the "virtual cable" outside the VPC against interfaces inside it, security groups, Direct Connect, the private DNS override (Concepts, Introduction)
