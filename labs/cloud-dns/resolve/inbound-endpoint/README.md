# From the data center to the cloud: an inbound endpoint

## Introduction

**What it is and the problem it solves.** In Amazon Web Services (AWS), the Domain Name System (DNS)
resolver every Virtual Private Cloud (VPC) has answers only the virtual machines (VMs) inside it: from outside the VPC you can't use it (Amazon VPC, *Understanding
Amazon DNS*; AWS PrivateLink Guide, *Access AWS services through AWS PrivateLink*). So a server in the
data center that needs a name from the cloud's private zone has nowhere to send the question. An
**inbound endpoint** is the door: an ordinary address in a subnet of the VPC, which the data center's
DNS server can reach over the virtual private network (VPN) and forward names to.

**Where it came from.** AWS added inbound endpoints on November 19, 2018, together with the outbound endpoints
and rules of the last lab, so that queries "that originate on-premises" could "resolve AWS hosted domains" over
Direct Connect or a VPN ([Shaun Ray, AWS News Blog, 2018](https://aws.amazon.com/blogs/aws/new-amazon-route-53-resolver-for-hybrid-clouds/));
`cloud-dns-primer` tells that launch, and Azure's answer to the same problem in 2022.

**Where this lab fits.** This is the fourth lab of the `resolve` series in the `cloud-dns` module. The
last lab, `cloud-dns-resolve-outbound-forwarding`, sent names from the cloud to the data center; this one
builds the other direction and shows why the two must not send a name back and forth. The next lab,
`cloud-dns-resolve-private-endpoints`, puts a cloud service at an address in your subnet.

## Before you start

- `cloud-dns-resolve-outbound-forwarding`: outbound endpoints, forwarding rules and system rules. This lab starts where it ended. `vpc-app`'s resolver forwards `corp.example` to the data center through the outbound endpoint `out-app`, and a system rule keeps `cloud.corp.example` in the cloud.
- `cloud-dns-primer`, Parts 3 and 4: forwarding both ways, in all three clouds.
- `basics-dns`: Unbound (the resolver), NSD (the authoritative server) and `dig`.
- The cloud foundations and cloud hybrid modules: route tables, stateful security groups, the transit gateway, and the site-to-site VPN with Border Gateway Protocol (BGP) over its two tunnels.

## Scenario

Kestrel Water's VMs in its AWS VPC `vpc-app` can now resolve the data center's names. The other direction still fails: the server `lan1` in the data center asks for `api.cloud.corp.example`, the billing application on `app1`, and gets "no such name" (NXDOMAIN). That name lives only in the private zone `cloud.corp.example`, which only `vpc-app`'s own resolver answers.

You give the data center a way in: an **inbound endpoint** in `vpc-app`, made with OpenTofu, with one address in each availability zone and a security group that lets the data center's DNS server ask; then a **conditional forwarder** for `cloud.corp.example` on that server, `dcdns`. You also see why the forwarder and the cloud's own rule must not send a name to each other, and what Google Cloud needs on top: a route back.

**The lab at a glance.** Read the lab as one line with a DNS server at each end:

- **The data center** is at one end. Its office server asks the data center's own DNS server, which holds the company's zone. That server sits in a subnet of its own behind the data center's router.
- **The VPN** is in the middle. It joins the data center's router to the cloud's transit gateway, over two tunnels.
- **The billing VPC** is at the other end. The transit gateway leads to the VPC's router, and behind that are the application's VM and the VPC's resolver, which holds the private zone.

In the last lab, questions traveled from the cloud to the data center. In this one they travel the other way: from the office server to the data center's DNS server, across the VPN, through the transit gateway and the VPC's router, to an address you create in the VPC. The answer comes back along the same line. Parts 1 and 2 build that path, one end at a time. Part 3 looks at both directions together, and Part 4 returns to the last lab's direction as Google Cloud does it.

The remaining nodes are the control node you type on, the node that takes your requests to the cloud, the second VPC, the Internet and its DNS, and the cloud services of the next lab.

| Node | Role | Addresses |
|---|---|---|
| `ctl` | you: OpenTofu in `/root/cloud`, `cloud-show` | `10.250.0.10` (the provider's control network) |
| `api` | the cloud's Application Programming Interface (API): moto, a mock of the real API that stores objects, and `cloudsync`, which builds the lab's network from them | `10.250.0.5` |
| `vra`, `app1` | `vpc-app`'s router and its VM | `vpc-app` `10.20.0.0/16`; `app1` `10.20.1.10` in subnet `app` |
| `rsa` | `vpc-app`'s resolver (the cloud's, you never log in to it in a real cloud) | `10.20.0.2`, `169.254.169.253`; the endpoints' addresses in `res-a` `10.20.2.0/24` and `res-b` `10.20.3.0/24` |
| `vrb`, `db1`, `rsb` | `vpc-data`, its VM and its resolver; idle here | `10.30.0.0/16`, `db1` `10.30.1.10` |
| `hub` | transit gateway `tgw`, route table `tgw-rt`, the cloud end of the VPN | autonomous system (AS) 64512 |
| `inet`, `pubdns` | the Internet and its DNS | `pubdns` `203.0.113.53` |
| `onprem1` | the data center's router, the VPN's customer gateway | `198.51.100.10`, AS 65010; local area network (LAN) `192.168.10.1`, DNS subnet `192.168.20.1` |
| `lan1` | a server in the data center; its resolver is `dcdns` | `192.168.10.10` |
| `dcdns` | the data center's DNS server: NSD for `corp.example`, Unbound for everything else | `192.168.20.53` |
| `svc` | the cloud services of the next lab; idle here | |

## Concepts for this lab

**The resolver is only for the inside.** Every VPC has a resolver at its base address plus two (`10.20.0.2` here) and at `169.254.169.253`. It answers the VMs in the VPC only: you can't use it from outside the VPC, and forwarding from your network to base + 2 is not supported. The data center needs an ordinary address in a subnet that its VPN can route to.

Sources: Amazon VPC, *Understanding Amazon DNS* (the two addresses); AWS PrivateLink Guide, *Access AWS services through AWS PrivateLink* (not from outside); Route 53, *Resolving DNS queries between VPCs and your network* (no forwarding to base + 2).

**An inbound endpoint is that address.** For each address you give it, the resolver creates a network interface in your VPC. Your DNS server forwards names there, and the endpoint hands each query to the VPC's resolver, which answers it as it would a VM's: its private zones, its rules, its recursion.

An inbound endpoint "doesn't change the behavior" of the resolver, "it just provides a path" from outside (Route 53, *How DNS resolvers on your network forward DNS queries to Resolver endpoints*). Three rules follow:

- **The endpoint's VPC decides the view.** The view is the set of names and answers a VPC's resolver gives. A private zone answers through the endpoint only if it is associated with the endpoint's VPC. `cloud.corp.example` is associated with `vpc-app`.
- **Two addresses, two availability zones.** Each endpoint takes two or more addresses in different availability zones: here `10.20.2.10` in `res-a` (zone a) and `10.20.3.10` in `res-b` (zone b).
- **A private path in.** An inbound endpoint needs AWS Direct Connect (AWS's private circuit) or a VPN to its VPC. Kestrel's VPN is that path, and the transit gateway learned the route to `dcdns`'s subnet, `192.168.20.0/24`, in the last lab.

Sources for the three rules: Route 53, *Considerations when creating inbound and outbound endpoints*; for the two addresses also Route 53, *Best practices for VPC Resolver*.

**What the endpoint replaces.** Before AWS added inbound endpoints in 2018 and Azure its DNS Private Resolver
in 2022, customers built DNS servers and forwarders of their own in the cloud (Introduction). The trade-off is the same in both clouds: no forwarder VMs to run and patch, but the door answers only
with the view of the network it sits in (the first rule above; for Azure, Microsoft Learn, *Azure DNS
Private Resolver endpoints and rulesets*).

**A security group guards the endpoint.** Its interfaces sit behind a security group, like a VM's, which must allow Transmission Control Protocol (TCP) and User Datagram Protocol (UDP) port 53 in. DNS mostly uses UDP, and retries over TCP when an answer is too large.

Security groups are **stateful**: the reply to an allowed request goes back out whatever the outbound rules say. That matters, because OpenTofu's AWS provider removes the allow-all outbound rule AWS gives a new group. Task 1's group has no outbound rule, and the endpoint still answers.

Sources: Route 53, *How DNS resolvers on your network forward DNS queries* (the two ports); Request for Comments (RFC) 7766 (the retry over TCP); Amazon VPC, *Control traffic to your AWS resources using security groups* (stateful); Terraform AWS provider, *aws_security_group* (the outbound rule).

**A conditional forwarder sends one zone elsewhere:** "names under this domain, ask that server." In Unbound it is a `forward-zone:` clause, the domain in `name:` and one `forward-addr:` per server. The servers listed "have to handle further recursion", which suits the cloud's resolver: it supports only recursive queries (Unbound, *unbound.conf(5)*; Amazon VPC, *Understanding Amazon DNS*).

`dcdns` already has a stub zone (a clause that sends a zone to its authoritative server) for `corp.example`, pointing at its own NSD, and a forward zone `.` sending everything else to the Internet's DNS. Unbound uses the most specific clause that matches, so a forward zone for `cloud.corp.example` wins over both.

<details class="deeper"><summary>Going deeper: how the lab builds the endpoint</summary>

moto stores the endpoint. `cloudsync`, the lab's reconciler, puts its addresses on `rsa`, the node that plays `vpc-app`'s resolver, and `vra` routes them there; both log every command in `/var/log/cloudsync.log`.

`cloudsync` also turns the endpoint's security group into a filter on `rsa`: its inbound rules let traffic in to the endpoint's addresses, replies to what they let in go back out, and everything else to those addresses is dropped.

</details>

## Part 1 — An inbound endpoint and its security group

**Why.** `dcdns` has to send its questions about `cloud.corp.example` somewhere it can reach across the VPN. Nothing in `vpc-app` listens for it yet: the resolver's two addresses are for the VMs inside.

**How.** Two resources go into a new file, `/root/cloud/inbound.tf`, beside `resolver.tf` from the last lab:

| Resource and argument | What it says |
|---|---|
| `aws_security_group` `dns_in`, `name = "dns-in"`, `vpc_id` | a new security group in `vpc-app` |
| two `ingress` blocks, `from_port = 53`, `to_port = 53`, `protocol` `"udp"` and `"tcp"` | DNS in, over both protocols |
| `cidr_blocks = ["192.168.20.53/32"]` | only from the data center's DNS server: lan1 and the rest of the data center ask `dcdns`, never the endpoint |
| `aws_route53_resolver_endpoint` `in`, `name = "in-app"` | the endpoint; `cloud-show` and the checks find it by this name |
| `direction = "INBOUND"` | queries come *into* the resolver here (`OUTBOUND`, in the last lab, sends them out) |
| `security_group_ids` | the group above; the provider requires at least one |
| two `ip_address` blocks, each `subnet_id` and `ip` | one address per subnet: `10.20.2.10` in `res-a`, `10.20.3.10` in `res-b`. `ip` is optional; without it the cloud picks a free address in the subnet |

The arguments are the provider's (Terraform AWS provider, *aws_route53_resolver_endpoint*). Fixed `ip` values are for the data center's sake: its forwarder names them.

```show
title: "The data center asks the endpoint"
text: "Step through a query from dcdns to the inbound endpoint and back, before and after Task 1."
simplifies: "The VPN and the transit gateway are one link; only the endpoint's first address is drawn. In AWS the endpoint's interfaces hand queries to the resolver inside the provider's network; here both live on rsa."
stage:
  nodes:
    dcdns: {at: [60, 160], kind: server, label: "dcdns 192.168.20.53"}
    onprem1: {at: [300, 160], kind: router, label: "onprem1"}
    hub: {at: [540, 160], kind: router, label: "hub: tgw-rt"}
    ep: {at: [800, 60], kind: host, label: "in-app 10.20.2.10"}
    rsa: {at: [800, 280], kind: server, label: "vpc-app resolver"}
  links: [dcdns-onprem1, {onprem1-hub: VPN}, hub-ep, ep-rsa]
tables:
  "security group dns-in":
    columns: [direction, protocol, port, from]
    rows: []
simulate:
  - caption: "Before Task 1 nothing in vpc-app owns 10.20.2.10. dig @10.20.2.10 from dcdns crosses the VPN, but no interface answers, and dig times out."
    send: [{path: [dcdns, onprem1, hub, ep], label: "A api.cloud…?", drop: "no endpoint"}]
  - caption: "tofu apply creates dns-in and the endpoint in-app. Its two addresses appear, one per zone, behind the group."
    tables: {"security group dns-in": {set: [["in", UDP, "53", "192.168.20.53/32"], ["in", TCP, "53", "192.168.20.53/32"]]}}
    ports: {ep:hub: {text: "dns-in", tone: ok}}
  - caption: "The same query now matches the UDP rule. The endpoint hands it to vpc-app's resolver, which holds the private zone cloud.corp.example."
    send: [{path: [dcdns, onprem1, hub, ep, rsa], label: "A api.cloud…?"}]
  - caption: "The answer leaves by the endpoint. dns-in has no outbound rule, but security groups are stateful: a reply to an allowed query goes out."
    send: [{path: [rsa, ep, hub, onprem1, dcdns], label: "10.20.1.10", color: "#2b8a3e"}]
```

**Predict.** `dns-in` lets in only `192.168.20.53`. After Task 1, you run the same `dig @10.20.2.10 api.cloud.corp.example` on `lan1` instead of `dcdns`. What does `lan1` get, and why is that the right result?

**Task 1.** On `ctl`, add the security group `dns-in` and the inbound endpoint `in-app` in `/root/cloud/inbound.tf`, then apply.

```bash on:ctl
cat > /root/cloud/inbound.tf <<'TF'
resource "aws_security_group" "dns_in" {
  name   = "dns-in"
  vpc_id = aws_vpc.app.id
  ingress {
    from_port   = 53
    to_port     = 53
    protocol    = "udp"
    cidr_blocks = ["192.168.20.53/32"]
  }
  ingress {
    from_port   = 53
    to_port     = 53
    protocol    = "tcp"
    cidr_blocks = ["192.168.20.53/32"]
  }
}

# The data center's server forwards cloud names to these two addresses, one per availability zone
resource "aws_route53_resolver_endpoint" "in" {
  timeouts {
    create = "3m"
    delete = "3m"
  }
  name               = "in-app"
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
cd /root/cloud && tofu apply
```

The new file `inbound.tf` sits beside `resolver.tf`, so the outbound endpoint and the rules of the last lab stay as they are: OpenTofu reads every `.tf` file in the folder. `tofu apply` shows a plan of two resources to add; type `yes`. Then read what the API holds:

```bash on:ctl
cloud-show dns | grep endpoint
```

```text
endpoint in-app rslvr-in-a15648c21587d5e7a inbound in vpc-app: 10.20.2.10, 10.20.3.10
endpoint out-app rslvr-out-068cc70830a2d091a outbound in vpc-app: 10.20.2.20, 10.20.3.20
```

Your identifiers differ: moto makes new ones each time. Now ask the endpoint directly from `dcdns`, at each address:

```bash on:dcdns
dig +short @10.20.2.10 api.cloud.corp.example A
dig +short @10.20.3.10 api.cloud.corp.example A
```

```text
10.20.1.10
10.20.1.10
```

`dig @server` asks that server instead of the one in `/etc/resolv.conf`. If it times out at first, wait a few seconds for `cloudsync` to build the endpoint on `rsa` and its filter, from `dns-in`:

```bash on:rsa
tail -n 10 /var/log/cloudsync.log
```

The lines name the endpoint `in-app` and its two addresses.

### What happened

Both addresses answer `10.20.1.10`, the record from the private zone.

The query crossed the VPN and the transit gateway, passed `dns-in`'s UDP rule, and reached the resolver, which answered from `vpc-app`'s view: the endpoint's VPC is associated with the zone.

The answer to the Predict: from `lan1` the query times out. `192.168.10.10` matches no rule in `dns-in`, so the endpoint drops it silently, as a security group drops anything it doesn't allow. That is what you want: the endpoint is a door into the cloud's resolver, and only the data center's DNS server needs the key.

<details class="deeper"><summary>Going deeper: when tight rules slow an endpoint down</summary>

AWS's own advice for busy endpoints points the other way. A security group tracks every connection it lets through, and each endpoint interface can track only so many. AWS recommends inbound rules for TCP and UDP 53 from `0.0.0.0/0` and outbound rules for all ports, because unrestricted rules aren't tracked. With tracking forced by restrictive rules, an endpoint address may handle as few as 1,500 queries per second (Route 53, *Resolver endpoint scaling*).

Kestrel's few queries are far from that, so this lab keeps the tight rule, which shows what the group does. A busy production endpoint trades it for throughput and keeps the filtering in front of the endpoint instead, for example on the data center's firewall.

</details>

```quiz
question: "You create in-app in vpc-data instead, a VPC the zone cloud.corp.example is NOT associated with, and keep everything else. What does dcdns get for api.cloud.corp.example from it?"
choices:
  - text: "NXDOMAIN, the answer a VM in vpc-data would get"
    correct: true
    why: "An inbound endpoint answers with its own VPC's view. Without the zone associated there, the resolver asks the public DNS, which has never heard of the name."
  - text: "10.20.1.10: an endpoint can see every private zone in the account"
    why: "A private zone answers only in the VPCs it is associated with, whether the query comes from a VM or through an endpoint."
  - text: "Nothing: an inbound endpoint must be in the VPC the VPN is attached to"
    why: "The endpoint needs a VPN or Direct Connect path to its VPC, but which VPC answers is about zone associations, not attachments."
```

## Part 2 — A conditional forwarder on the data center's server

**Why.** The endpoint answers, but only when asked by address. The data center's machines don't know about it: they ask `dcdns`, and `dcdns` still sends every name outside `corp.example` to the Internet's DNS, which has no `cloud.corp.example`.

**How.** One more clause in Unbound on `dcdns`, in a file of its own under `/etc/unbound/conf.d/`, which `dcdns`'s main configuration includes:

| Line | What it does |
|---|---|
| `forward-zone:` with `name: "cloud.corp.example."` | names under `cloud.corp.example` go to the servers below; the trailing dot marks a full name |
| `forward-addr: 10.20.2.10` and `forward-addr: 10.20.3.10` | the endpoint's two addresses. Listing both means one zone of the cloud can fail and the forwarder still has a server to ask; which address Unbound asks for a given query is its own choice |
| `server:` with `domain-insecure: "cloud.corp.example."` | don't check Domain Name System Security Extensions (DNSSEC) signatures under this name |

`domain-insecure` makes Unbound ignore the DNSSEC chain of trust toward the name, which it needs because the private zone is unsigned (Unbound, *unbound.conf(5)*). This lab's `dcdns` has no trust anchor, so it doesn't validate and the line changes nothing yet; a real data center server probably does.

`unbound-control reload` rereads the configuration without a restart.

```show
title: "lan1 asks, dcdns forwards"
text: "Step through lan1's lookup of api.cloud.corp.example, before and after the forwarder."
simplifies: "The VPN, the transit gateway and the endpoint are one link from onprem1 to the resolver; caching is left out until the last step."
stage:
  nodes:
    lan1: {at: [60, 160], kind: host, label: "lan1"}
    dcdns: {at: [300, 160], kind: server, label: "dcdns"}
    pub: {at: [300, 20], kind: cloud, label: "pubdns"}
    onprem1: {at: [540, 160], kind: router, label: "onprem1"}
    rsa: {at: [820, 160], kind: server, label: "in-app → resolver"}
  links: [lan1-dcdns, dcdns-pub, dcdns-onprem1, {onprem1-rsa: VPN}]
tables:
  "dcdns: where names go":
    columns: [name, sent to]
    rows:
      - [corp.example, "NSD on 127.0.0.1@5353"]
      - [".", "203.0.113.53 (pubdns)"]
simulate:
  - caption: "Before Task 2: lan1 asks dcdns. cloud.corp.example is under corp.example, so the stub zone sends it to NSD, which has no such name."
    send: [{from: lan1, to: dcdns, label: "A api.cloud…?"}, {from: dcdns, to: lan1, label: NXDOMAIN, color: "#c92a2a", at: 0.9}]
  - caption: "Task 2 adds a forward zone for cloud.corp.example. It is more specific than corp.example, so it wins for every name under it."
    tables: {"dcdns: where names go": {set: [["cloud.corp.example", "10.20.2.10, 10.20.3.10"]]}}
  - caption: "lan1 asks again. dcdns sends the query, with recursion left to the server, to one of the endpoint's addresses, across the VPN."
    send: [{from: lan1, to: dcdns, label: "A api.cloud…?"}, {path: [dcdns, onprem1, rsa], label: "A api.cloud…?", at: 0.8}]
  - caption: "The cloud's resolver answers from the private zone. dcdns caches the answer for its time to live and passes it to lan1."
    send: [{path: [rsa, onprem1, dcdns, lan1], label: "10.20.1.10", color: "#2b8a3e"}]
```

**Predict.** Before you change anything, `lan1` gets NXDOMAIN for `api.cloud.corp.example`. Who says so: the Internet's DNS on `pubdns`, or a server in the data center? (Look at the table on the card.)

**Task 2.** On `dcdns`, add a forward zone for `cloud.corp.example` to the endpoint's two addresses, and reload Unbound.

```bash on:dcdns
cat > /etc/unbound/conf.d/cloud-inbound.conf <<'CONF'
server:
  # the private zone has no DNSSEC signatures to check
  domain-insecure: "cloud.corp.example."
forward-zone:
  name: "cloud.corp.example."
  forward-addr: 10.20.2.10
  forward-addr: 10.20.3.10
CONF
unbound-control -c /etc/unbound/unbound.conf reload
```

`unbound-control` prints `ok`. Then, in a second terminal on `dcdns`, watch DNS on its interface while `lan1` asks:

```bash on:dcdns
timeout 20 tcpdump -lni eth1 udp port 53
```

```bash on:lan1
dig +short api.cloud.corp.example A
dig +short db.corp.example A
```

```text
10.20.1.10
192.168.10.20
```

```show
title: "A forwarded lookup on dcdns's link, live"
text: "Live. Run dig api.cloud.corp.example on lan1, or the test Task 2: lan1 gets 10.20.1.10 for api.cloud.corp.example from dcdns: lan1's query arrives on dcdns's eth1, dcdns asks the inbound endpoint, and both answers go back."
live:
  link: dcdns:eth1
  filter: udp port 53
  label: DNS
  color: "#1c7ed6"
  after: 2
```

For the first name, `tcpdump` shows `lan1`'s query arriving from `192.168.10.10`, `dcdns` asking `10.20.2.10` or `10.20.3.10` from `192.168.20.53`, the endpoint's answer, and `dcdns`'s answer to `lan1`.

The second name never leaves `dcdns`: NSD answers it locally. Run the first `dig` again and only `lan1`'s query and its answer appear: `dcdns` answers from its cache.

### What happened

The answer to the Predict: a server in the data center. `cloud.corp.example` sits under `corp.example`, so `dcdns`'s stub zone sent it to NSD, the authority for `corp.example`, which said there was no such name. Task 2's more specific clause now takes everything under `cloud.corp.example`, and NSD keeps the rest.

This half is plain DNS configuration that any server can do; the cloud's half is the endpoint. Each knows the other only by address, so if `in-app` were recreated without fixed `ip` values, this file would break: a reason to keep the `ip` arguments.

**Measure it.** In the **Viewer**'s **Experiments** tab, set **dcdns's cache** to *Emptied first* and press **▶ Run**: `lan1` asks for `api.cloud.corp.example` five times, one second apart. Pin the run, add delay to `dcdns`'s link, and run again. The delay is on every packet `dcdns` sends: how many times does the first lookup pay it, and the cached ones?

```quiz
question: "lan1 asks for api.cloud.corp.example twice within a minute. How many queries reach the inbound endpoint?"
choices:
  - text: "One: dcdns caches the answer for the record's time to live"
    correct: true
    why: "The forwarder is a caching resolver. The record's time to live is 300 seconds, so the second answer comes from dcdns's cache."
  - text: "Two, one to each endpoint address"
    why: "Two addresses give the forwarder a choice and a fallback; a cached name isn't asked again at all."
  - text: "Two: forwarded zones are never cached"
    why: "Unbound caches forwarded answers like any other; the forwarder changes where it asks, not whether it remembers."
```

## Part 3 — Two directions that must not meet

**Why.** Kestrel now forwards both ways. The cloud sends `corp.example` to `dcdns` (the last lab's rule `corp`), and `dcdns` sends `cloud.corp.example` to the cloud. But `cloud.corp.example` is *under* `corp.example`. A careless pair of rules can pass one name back and forth forever.

**How.** Follow `api.cloud.corp.example` into the endpoint with only the last lab's first rule in place:

1. `dcdns` forwards it to `in-app`, because of Task 2.
2. The query reaches `vpc-app`'s resolver, which treats it as it would a VM's query. The forwarding rule `corp` covers `corp.example` and all its subdomains, and a rule for a name wins over a private zone of the same name. So the resolver forwards it, through `out-app`, to `dcdns`.
3. `dcdns` gets a query for `api.cloud.corp.example` from `10.20.2.20` and forwards it to `in-app`. Back to step 2.

Sources for step 2: Route 53, *Using rules to control which queries are forwarded* and *Considerations when working with a private hosted zone*.

AWS names this exact pattern: don't associate a VPC with a Resolver rule and with its inbound endpoint, "whether it's a direct target of the endpoint, or through an on-premises DNS server", because the query can be "continually passed between the inbound and outbound endpoints" (Route 53, *Avoid loop configurations with Resolver endpoints*).

Azure gives the same warning for its rulesets (Azure's lists of forwarding rules): don't link a ruleset with a rule toward an inbound endpoint to the virtual network (VNet) that holds the endpoint (Microsoft Learn, *Azure DNS Private Resolver endpoints and rulesets*).

```show
title: "A name passed back and forth"
text: "Step through api.cloud.corp.example entering the cloud with only the rule corp, then with the system rule cloud that Task 4 of the last lab added."
simplifies: "The VPN and both endpoints are drawn as two links; each resolver is one box. Timeouts and retries are left out: each round is one step."
stage:
  nodes:
    lan1: {at: [60, 160], kind: host, label: "lan1"}
    dcdns: {at: [330, 160], kind: server, label: "dcdns"}
    rsa: {at: [760, 160], kind: server, label: "vpc-app resolver"}
    zone: {at: [760, 320], kind: server, label: "zone cloud.corp.example"}
  links:
    - lan1-dcdns
    - {dcdns-rsa: VPN}
    - rsa-zone
tables:
  "vpc-app's rules":
    columns: [domain, type, target]
    rows:
      - [corp.example, forward, 192.168.20.53]
simulate:
  - caption: "lan1 asks dcdns. Its forward zone sends the name to the inbound endpoint in-app."
    send: [{from: lan1, to: dcdns, label: "A api.cloud…?"}, {from: dcdns, to: rsa, label: "to in-app", at: 0.8}]
  - caption: "Without the system rule, only corp matches, and a rule beats the private zone. The resolver forwards the name through out-app to dcdns."
    send: [{from: rsa, to: dcdns, label: "via out-app", color: "#c92a2a"}]
  - caption: "dcdns sees a new query for a name under cloud.corp.example and sends it to in-app again. The round repeats until one side gives up."
    send: [{from: dcdns, to: rsa, label: "to in-app", color: "#c92a2a"}, {from: rsa, to: dcdns, label: "via out-app", color: "#c92a2a", at: 0.9}]
    ports: {lan1:dcdns: {text: "SERVFAIL or timeout", tone: bad}}
  - caption: "With the system rule cloud.corp.example, the more specific rule wins. The resolver answers from its own zone, and the name never leaves the cloud."
    tables: {"vpc-app's rules": {set: [["cloud.corp.example", system, "the resolver itself"]]}}
    send: [{from: dcdns, to: rsa, label: "to in-app"}, {from: rsa, to: zone, label: lookup, at: 0.8}, {path: [zone, rsa, dcdns, lan1], label: "10.20.1.10", color: "#2b8a3e", at: 1.6}]
```

**Predict.** Someone deletes the system rule `cloud` from `system-rule.tf` and applies. Which machines notice first: `lan1` in the data center, `app1` in the cloud, or both? And which rule could you change instead, if the system rule had to stay away?

### What happened

Both notice. `app1`'s own question also matches only `corp`, so the resolver forwards it to `dcdns`, which forwards it to `in-app`, and the circle starts from the cloud's side.

Neither resolver can tell its own question is coming back: each round is a new query from another address. A timeout or a limit ends it, the user sees SERVFAIL or a slow failure, and both logs fill with the same name.

The system rule breaks the circle where the zone is known to be local: the most specific rule wins, so `cloud.corp.example` stays with the resolver (Route 53, *Resolving DNS queries between VPCs and your network*).

Other fixes remove one arrow instead: forward only the zones the data center really holds, or put the inbound endpoint in a VPC the rule `corp` isn't associated with, the layout AWS's guidance points to.

```quiz
question: "Why can't the cloud's resolver spot the loop by itself?"
choices:
  - text: "Each pass is a new query from another server's address, so nothing marks it as the same question"
    correct: true
    why: "dcdns asks from 192.168.20.53, the cloud asks from out-app's addresses; a forwarded query carries no history of where it has been."
  - text: "It can, but only for TCP queries"
    why: "Neither protocol carries the path a query took; TCP only changes how the bytes travel."
  - text: "The inbound endpoint hides the query's name from the resolver"
    why: "The endpoint hands the full query to the resolver, which answers it as it would a VM's."
```

## Part 4 — Google Cloud: forwarded queries from 35.199.192.0/19

**Why.** Kestrel's next acquisition runs on Google Cloud. Most of today's design maps one to one; one part needs a route AWS never asked for. moto mocks AWS only, so the lab builds this case by hand, in Linux and FRR.

The difference is in the last lab's direction, cloud to data center. Google Cloud's form of a forwarding rule is a **forwarding zone**.

When Cloud DNS forwards a query to a server in your data center, the query doesn't come from an address in your VPC, as AWS's `out-app` addresses do.

It comes from `35.199.192.0/19`, a range Cloud DNS uses "for all customers", reachable only from a VPC network or a network connected to one (Cloud DNS, *Forwarding zones*). Two things follow:

- **A route back.** The data center needs a route for `35.199.192.0/19` with its next hop toward the VPC network the query came from, through any of its Cloud VPN tunnels or its private circuits' attachments. With a static VPN you add that route by hand; with dynamic routing you add `35.199.192.0/19` as a custom route advertisement on the BGP session of Cloud Router, Google Cloud's managed BGP router (same page).
- **A firewall opening.** The data center's firewall must permit TCP and UDP port 53 from that range (same page). In Kestrel's case that is `dcdns`'s `access-control`, which allows the outbound endpoint's two addresses today.

```show
title: "Google Cloud: the reply needs a way home"
text: "Step through Cloud DNS forwarding corp.example to dcdns, in Kestrel's data center, before and after Cloud Router advertises 35.199.192.0/19."
simplifies: "Cloud DNS and Cloud Router are one box; the VPN is one link. Task 3 builds the same path by hand, with a static route on onprem1 in place of Cloud Router's advertisement."
stage:
  nodes:
    vm: {at: [60, 160], kind: host, label: "VM in a VPC network"}
    cdns: {at: [320, 160], kind: cloud, label: "Cloud DNS + Cloud Router"}
    onprem1: {at: [600, 160], kind: router, label: "onprem1"}
    inet: {at: [600, 20], kind: cloud, label: "the Internet"}
    dcdns: {at: [860, 160], kind: server, label: "dcdns"}
  links: [vm-cdns, {cdns-onprem1: VPN}, onprem1-inet, onprem1-dcdns]
tables:
  "onprem1: route for 35.199.192.x":
    columns: [prefix, next hop]
    rows:
      - ["0.0.0.0/0", "the Internet (eth1)"]
simulate:
  - caption: "The VM asks for db.corp.example. A forwarding zone matches, and Cloud DNS sends the query to 192.168.20.53 from an address in 35.199.192.0/19, not from the VM."
    send: [{path: [vm, cdns, onprem1, dcdns], label: "from 35.199.192.x"}]
  - caption: "dcdns replies to 35.199.192.x. onprem1 has no route for that range from the cloud, so its default route sends the reply to the Internet, where the range leads nowhere."
    send: [{path: [dcdns, onprem1, inet], label: "reply", color: "#c92a2a", drop: "wrong way"}]
  - caption: "Cloud Router adds 35.199.192.0/19 to what it advertises over the VPN's BGP session. onprem1 learns the route."
    tables: {"onprem1: route for 35.199.192.x": {set: [["35.199.192.0/19", "the VPN, from Cloud Router"]]}}
  - caption: "Now the reply follows the tunnel back to the VPC network that asked, and the VM gets its answer. dcdns must also allow the range."
    send: [{path: [dcdns, onprem1, cdns, vm], label: "192.168.10.20", color: "#2b8a3e"}]
```

**Predict.** Suppose the cloud's resolver sent this lab's forwarded queries from `35.199.192.5`. Where would `onprem1` send `dcdns`'s reply today? Decide, then ask `onprem1`:

```on:onprem1
show ip route 35.199.192.5
```

```text
Routing entry for 0.0.0.0/0
  Known via "static", distance 1, metric 0, best
  Last update 00:49:17 ago
  * 198.51.100.0, via eth1, weight 1
```

Your `Last update` time differs.

### What happened

The reply would leave by the Internet uplink: `onprem1` learns only `10.20.0.0/16` over the VPN, so any other address follows the default route. With AWS that never mattered, since `out-app`'s addresses are inside `10.20.0.0/16`. Google Cloud's source range belongs to no customer's VPC, so nothing advertises it unless you ask Cloud Router to.

> **Think about it:** Kestrel's firewall team wants `dcdns` to accept forwarded queries only from its own cloud. With `35.199.192.0/19` shared "for all customers", what does an allow rule for that range promise, and what else limits who can reach `dcdns` from it?

```quiz
question: "Kestrel moves the cloud side to Google Cloud and keeps dcdns. Which changes does the data center need for cloud-to-data-center forwarding?"
choices:
  - text: "A route for 35.199.192.0/19 back over the VPN, and dcdns allowing TCP and UDP 53 from that range"
    correct: true
    why: "Cloud DNS forwards from 35.199.192.0/19; the reply must return through the same VPC network's tunnels, and the server must accept the range."
  - text: "Only an access-control line for the VM's address"
    why: "The VM's address never reaches dcdns: Cloud DNS sends the query from 35.199.192.0/19."
  - text: "Nothing: the route to the VPC network's subnets already covers it"
    why: "35.199.192.0/19 is not in any of the VPC network's subnet ranges, so those routes don't cover it."
```

**Built by hand,** with no cloud API behind it: `rsa` plays Cloud DNS's source, `35.199.192.5` (Going deeper, below).

**Task 3.** Make `rsa`'s query from `35.199.192.5` get `dcdns`'s answer for `db.corp.example`: on `onprem1`, a route for `35.199.192.0/19` over both tunnels; on `dcdns`, an `access-control` entry for the range in `/etc/unbound/conf.d/`. First watch it fail:

```bash on:dcdns
tcpdump -lni eth1 host 35.199.192.5
```

```bash on:rsa
dig +time=2 +tries=3 -b 35.199.192.5 @192.168.20.53 db.corp.example A
```


```text
;; communications error to 192.168.20.53#53: timed out
;; communications error to 192.168.20.53#53: timed out
;; communications error to 192.168.20.53#53: timed out
;; no servers could be reached
```

```text
05:56:44.321836 IP 35.199.192.5.48592 > 192.168.20.53.53: 13305+ [1au] A? db.corp.example. (56)
05:56:44.323115 IP 192.168.20.53.53 > 35.199.192.5.48592: 13305 Refused-$ [0q] 0/0/0 (12)
05:56:46.340293 IP 35.199.192.5.58314 > 192.168.20.53.53: 13305+ [1au] A? db.corp.example. (56)
05:56:46.344950 IP 192.168.20.53.53 > 35.199.192.5.58314: 13305 Refused-$ [0q] 0/0/0 (12)
```

(trimmed to two tries.) `dcdns` answers; the replies take `onprem1`'s default route.

```on:onprem1
configure terminal
ip route 35.199.192.0/19 169.254.10.1
ip route 35.199.192.0/19 169.254.10.5
end
```

```text
35.199.192.0/19 nhid 33 proto 196 metric 20 
	nexthop via 169.254.10.1 dev tunnel1 weight 1 
	nexthop via 169.254.10.5 dev tunnel2 weight 1 
```

Ask again: now `status: REFUSED` comes back.

```bash on:dcdns
cat > /etc/unbound/conf.d/cloud-google.conf <<'CONF'
server:
  access-control: 35.199.192.0/19 allow
CONF
unbound-control -c /etc/unbound/unbound.conf reload
```

```text
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 50853
;; ANSWER SECTION:
db.corp.example.	300	IN	A	192.168.10.20
```

(trimmed to the status and the answer.)

```show
title: "One forwarded query, two fixes"
text: "Step through the query from 35.199.192.5 as Task 3 fixes the way back, then dcdns's access control."
simplifies: "The two tunnels are one link; vra and hub are drawn as the cloud."
stage:
  nodes:
    rsa: {at: [60, 160], kind: server, label: "rsa: 35.199.192.5"}
    cloud: {at: [320, 160], kind: cloud, label: "vra + hub"}
    onprem1: {at: [600, 160], kind: router, label: "onprem1"}
    inet: {at: [600, 20], kind: cloud, label: "the Internet"}
    dcdns: {at: [860, 160], kind: server, label: "dcdns"}
  links: [rsa-cloud, {cloud-onprem1: VPN}, onprem1-inet, onprem1-dcdns]
simulate:
  - caption: "Before: the query arrives; dcdns refuses it, and the refusal follows onprem1's default route to the Internet. dig sees a timeout."
    send: [{path: [rsa, cloud, onprem1, dcdns], label: "A? db"}, {path: [dcdns, onprem1, inet], label: "REFUSED", color: "#c92a2a", drop: "wrong way", at: 1}]
  - caption: "With the route over the tunnels, the refusal comes home: now dig can say what is wrong."
    send: [{path: [rsa, cloud, onprem1, dcdns], label: "A? db"}, {path: [dcdns, onprem1, cloud, rsa], label: "REFUSED", color: "#e8590c", at: 1}]
  - caption: "With 35.199.192.0/19 in access-control, the answer comes back: 192.168.10.20."
    send: [{path: [rsa, cloud, onprem1, dcdns], label: "A? db"}, {path: [dcdns, onprem1, cloud, rsa], label: "192.168.10.20", color: "#2b8a3e", at: 1}]
```

### What happened

One timeout, two faults: tcpdump on `dcdns` showed the lost reply; the route turned it into REFUSED.

<details class="deeper"><summary>Going deeper: Google's inbound side, how the lab builds this Part, and the dynamic way</summary>

**How.** The direction of this lab, data center to cloud, works as in AWS. An **inbound server policy** on a VPC network creates entry points, one internal address from the primary range of each subnet.

A query that reaches one is tied to the VPC network and region of the VPN tunnel or attachment that received it (Cloud DNS, *DNS server policies*). The data center's forwarder names those addresses, as `dcdns` names `in-app`'s.

Nothing here comes from the API: the lab's init scripts set it up by hand. `rsa`, `vpc-app`'s resolver, holds `35.199.192.5` on a dummy interface, `gcdns0`, and plays Cloud DNS sending a forwarded query: `dig -b 35.199.192.5` sends from that address.

`vra` routes the range to `rsa`, and `hub` sends what comes back from the tunnels for `35.199.192.0/19` to `vpc-app`, by a policy rule and a table of its own (240), not by a route in `tgw-rt`. So `hub`'s BGP doesn't announce the range, as Cloud Router doesn't until you add a custom advertisement.

What is left is the data center's half, which is yours. The route on `onprem1` is the static VPN way, since the lab's `hub` plays no Cloud Router.

On Google Cloud with dynamic routing, the route back comes from Cloud Router's custom advertisement of `35.199.192.0/19` instead of a static route, and the data center's firewall needs the same opening for TCP and UDP 53 (Cloud DNS, *Forwarding zones*).

Every Google Cloud customer's forwarded queries come from this range, so the opening admits the range, not your project; what limits it to your cloud is that the range is reachable only through your own tunnels.

</details>

## Three clouds compared

| | AWS | Azure | Google Cloud | This lab |
|---|---|---|---|---|
| The data center's way in | Route 53 VPC Resolver inbound endpoint: an interface per address, two or more in different zones | DNS Private Resolver inbound endpoint: an address in a subnet delegated only to `Microsoft.Network/dnsResolvers` | inbound server policy: an entry point in each subnet's primary range | `in-app`, `10.20.2.10` and `10.20.3.10`, on `rsa` |
| Which names it answers | the endpoint's VPC: its associated private zones and its rules | private DNS zones linked to the endpoint's VNet | the network of the VPN tunnel or attachment that received the query | `vpc-app`'s view |
| What filters it | the endpoint's security group, TCP and UDP 53 | Microsoft's Private Resolver pages name no filter of the endpoint's own: the delegated subnet holds nothing else | the server policy pages name no firewall rule for entry points | `dns-in`, from `192.168.20.53/32` |
| Where forwarded queries come from | the outbound endpoint's addresses, in your VPC | the outbound endpoint's subnet, in your VNet | `35.199.192.0/19`, shared by all customers: needs a route back and a firewall opening | `10.20.2.20`, `10.20.3.20` |
| The loop warning | don't associate a VPC with a rule and its own inbound endpoint | don't link such a ruleset to the inbound endpoint's VNet | the server policy pages give no loop warning for inbound policies | the system rule `cloud` breaks it |

## Summary

- A VPC's resolver answers only from inside the VPC, so a data center needs an inbound endpoint: ordinary addresses in the VPC's subnets that its DNS server can reach over a VPN or a private circuit.
- The endpoint changes nothing about the resolver; it answers with the view of its own VPC, so a private zone must be associated with that VPC.
- You built an endpoint with two addresses in two availability zones, behind a security group that lets in only the data center's DNS server, and got the private record from both addresses.
- The data center's half is a conditional forwarder for the cloud's zone; with it, an ordinary data center server resolved the cloud's name without knowing about the endpoint.
- Two directions of forwarding can pass one name back and forth, because each pass is a new query from another address; a system rule for the cloud's own zone stops it.
- Google Cloud's forwarded queries come from a range shared by all its customers, so the data center needs a route for that range back over the VPN and must allow it on port 53.
- You fixed that case by hand in two steps: the route turned a timeout into a refusal, and the access rule turned the refusal into an answer.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Inbound endpoint | addresses in your VPC through which queries from outside reach the VPC's resolver | Concepts for this lab |
| View | the names and answers a VPC's resolver gives, set by the VPC's zones and rules | Concepts for this lab |
| Stateful | said of a filter that lets the reply to an allowed request out whatever the outbound rules say | Concepts for this lab |
| Conditional forwarder | a setting that sends the names under one domain to a given server | Concepts for this lab |
| Stub zone | the Unbound clause that sends a zone to its authoritative server | Concepts for this lab |
| Forwarding loop | one name passed again and again between the inbound and outbound endpoints | Part 3 |
| System rule | a more specific rule that keeps a subdomain with the VPC's resolver | Part 3 |
| Forwarding zone | Google Cloud's form of a forwarding rule | Part 4 |
| Custom route advertisement | a range you add to what Cloud Router announces over its BGP session | Part 4 |
| Inbound server policy | Google Cloud's inbound side: an entry point in each subnet of a VPC network | Part 4 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check cloud-dns-resolve-inbound-endpoint
```

## Security lens

- **The endpoint is a door into your resolver.** Anything that reaches `in-app` can ask `vpc-app`'s resolver anything, private zones included, and make it recurse for any name. Keep its security group to the data center's DNS servers, as `dns-in` does, unless scale forces the open rules of Part 1's fold; then filter in front of it.
- **Forward only what you own, and watch for loops.** A narrow forwarder sends one zone across the VPN, and narrow rules keep Part 3's loop away. `dcdns`'s query log (`/var/log/unbound.log`) shows a loop first: one name arriving again and again from `10.20.2.20` and `10.20.3.20`.
- **A shared source range is not an identity.** In Google Cloud, allowing `35.199.192.0/19` on the data center's firewall says only that a query came out of Cloud DNS. What keeps others out is the private path: the range is reachable only from VPC networks and the networks connected to them.

## Further consideration

1. AWS's loop advice points to a VPC with the inbound endpoint and no forwarding rules associated. Sketch Kestrel's design that way: which VPC would hold `in-app`, which zones would it need associated, and what would that cost compared with one system rule?
2. The forwarder lists both endpoint addresses. What happens to lookups from `lan1` if zone a fails, and how quickly does `dcdns` stop trying `10.20.2.10`? Where would you look to find out?
3. In the next lab, `app1` reaches a cloud service through a private endpoint whose name only `vpc-app`'s resolver changes. What would `dcdns` need so that `lan1` gets the private answer too?

## Reference

- [Amazon VPC User Guide, *Understanding Amazon DNS*](https://docs.aws.amazon.com/vpc/latest/userguide/AmazonDNS-concepts.html): base + 2 and `169.254.169.253`; only recursive queries (Introduction, Concepts)
- [AWS PrivateLink Guide, *Access AWS services through AWS PrivateLink*](https://docs.aws.amazon.com/vpc/latest/privatelink/privatelink-access-aws-services.html): the Route 53 VPC Resolver can't be used from outside the VPC (Introduction, Concepts)
- [Route 53 Developer Guide, *Resolving DNS queries between VPCs and your network*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/resolver-overview-DSN-queries-to-vpc.html): forwarding to base + 2 from your network is not supported; most specific rule (Concepts, Part 3)
- [Route 53 Developer Guide, *How DNS resolvers on your network forward DNS queries to Resolver endpoints*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/resolver-overview-forward-network-to-vpc.html): an interface per address, security group with TCP and UDP 53, the steps of an inbound query, the endpoint doesn't change the resolver's behavior (Concepts, Part 1)
- [Route 53 Developer Guide, *Considerations when creating inbound and outbound endpoints*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/resolver-choose-vpc.html): two or more addresses in different zones, associate the zone with the endpoint's VPC, Direct Connect or VPN required (Concepts)
- [Route 53 Developer Guide, *Best practices for VPC Resolver*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/best-practices-resolver.html); [*Avoid loop configurations with Resolver endpoints*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/best-practices-resolver-endpoints.html); [*Resolver endpoint scaling*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/best-practices-resolver-endpoint-scaling.html): at least two zones, the loop pattern, connection tracking and the recommended open rules, as low as 1,500 queries per second per address when tracked (Concepts, Part 1, Part 3)
- [Route 53 Developer Guide, *Using rules to control which queries are forwarded*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/resolver-overview-forward-vpc-to-network-using-rules.html): a rule covers a domain and its subdomains, system rules (Part 3)
- [Route 53 Developer Guide, *Considerations when working with a private hosted zone*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/hosted-zone-private-considerations.html): a rule for the same name wins over a private zone (Part 3)
- [Amazon VPC User Guide, *Control traffic to your AWS resources using security groups*](https://docs.aws.amazon.com/vpc/latest/userguide/vpc-security-groups.html): security groups are stateful (Concepts, Part 1)
- [Terraform AWS provider, *aws_route53_resolver_endpoint*](https://github.com/hashicorp/terraform-provider-aws/blob/main/website/docs/r/route53_resolver_endpoint.html.markdown): `direction`, `ip_address` with `subnet_id` and optional `ip`, required `security_group_ids` (Part 1); [*aws_security_group*](https://github.com/hashicorp/terraform-provider-aws/blob/main/website/docs/r/security_group.html.markdown): the default allow-all egress rule is removed (Concepts)
- [Unbound, *unbound.conf(5)*](https://unbound.docs.nlnetlabs.nl/en/latest/manpages/unbound.conf.html): `forward-zone`, `forward-addr`, recursion left to the forward servers, stub zones, `domain-insecure` (Concepts, Part 2); [*unbound-control(8)*](https://unbound.docs.nlnetlabs.nl/en/latest/manpages/unbound-control.html): `reload` (Part 2)
- [Microsoft Learn, *Azure DNS Private Resolver overview*](https://learn.microsoft.com/en-us/azure/dns/dns-private-resolver-overview): inbound endpoint in a delegated subnet, conditional forwarders on-premises (comparison); [*Azure DNS Private Resolver endpoints and rulesets*](https://learn.microsoft.com/en-us/azure/dns/private-resolver-endpoints-rulesets): zones linked to the endpoint's VNet are resolved, the loop warning (Part 3, comparison)
- [Cloud DNS, *DNS server policies*](https://docs.cloud.google.com/dns/docs/server-policies-overview): inbound entry points from each subnet's primary range, tied to the tunnel's or attachment's network and region (Part 4, comparison)
- [RFC 7766](https://www.rfc-editor.org/rfc/rfc7766.html): DNS over TCP, and retrying over TCP after a truncated UDP answer (Concepts)
- [Shaun Ray, *New – Amazon Route 53 Resolver for Hybrid Clouds*, AWS News Blog, November 19, 2018](https://aws.amazon.com/blogs/aws/new-amazon-route-53-resolver-for-hybrid-clouds/): inbound endpoints for queries from on-premises, addresses per subnet, DNS servers and forwarders before (Introduction)
- [Cloud DNS, *Forwarding zones*](https://docs.cloud.google.com/dns/docs/zones/forwarding-zones): `35.199.192.0/19` for all customers, the route back through the same VPC network, custom route advertisement on Cloud Router, TCP and UDP 53 on the on-premises firewall (Part 4, comparison)
