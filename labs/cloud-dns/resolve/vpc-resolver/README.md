# The resolver every VPC has, and a private zone

## Introduction

**What it is and the problem it solves.** Every virtual machine (VM) needs a Domain Name System (DNS)
resolver before anyone configures anything, or nothing that opens a connection by name could start. In a
cloud the provider supplies one. In Amazon Web Services (AWS) it is the Route 53 VPC Resolver, built into
every Virtual Private Cloud (VPC) at the VPC's primary range plus two and at `169.254.169.253` (Amazon
VPC, *Understanding Amazon DNS*). It answers public names from the start, but it knows nothing about a name
only your company should see. A **private hosted zone** fills that gap: records that answer only inside
the VPCs you associate with the zone (same page).

**Where it came from.** `cloud-dns-primer` tells the story: Route 53 launched in December 2010, and the resolver
in every VPC, long known as "the .2 resolver", got its name, Route 53 Resolver, on November 19, 2018.

**Where it's used today.** It is the default. Each VPC uses its Region's default Dynamic Host Configuration
Protocol (DHCP) option set unless you give it another, and that set's DNS server is always
AmazonProvidedDNS, this resolver (Amazon VPC User Guide, *DHCP option set concepts*). So every lookup in
this module, forwarded or not, starts here.

**Where this lab fits.** This is the first lab of the `cloud-dns` module and of its `resolve` series, right
after the reading `cloud-dns-primer`. You find the resolver, make a private zone and share it with a second
VPC. The next lab, `cloud-dns-resolve-split-horizon`, gives a private zone the same name as a public one,
and `cloud-dns-resolve-outbound-forwarding` then sends names on to the data center.

## Before you start

- `cloud-dns-primer`, Parts 1 and 2: the VPC resolver, private zones and association, which this lab builds.
- `cloud-hybrid-dc`: the Virtual Private Network (VPN) between the data center and `vpc-app`, already up when this lab starts.
- `basics-dns`: `dig`, Unbound and NSD, the programs the lab's resolvers are made of.
- `auto-opentofu`: writing resources in OpenTofu, reading a plan and applying it.
- The cloud foundations module: subnets, route tables and security groups in a VPC.

## Scenario

Kestrel Water has two VPCs in its cloud: `vpc-app` (`10.20.0.0/16`) runs the billing application on `app1`, and `vpc-data` (`10.30.0.0/16`) runs the analytics team's `db1`. The data center is joined to `vpc-app` by the VPN you built in `cloud-hybrid`. Billing now wants a name for its service, `api.cloud.corp.example`, that only Kestrel's own machines can look up.

You find the resolver the cloud already gives every VM, make a private hosted zone with OpenTofu, and then let `vpc-data` use it too.

The lab has two sides. On the cloud side are the two VPCs, each with its own router, its own resolver and one VM. On the other side is the data center, with a router, a DNS server and one server that uses it. The transit gateway holds the cloud's end of the VPN between the two sides, and only the billing VPC is attached to it. Beside them sit your control node, the node that takes your requests to the cloud, and a stand-in for the Internet's DNS. This lab works inside the two VPCs; the table gives every node.

| Node | Role | Addresses |
|---|---|---|
| `ctl` | you: OpenTofu in `/root/cloud`, `cloud-show` | `10.250.0.10` (provider control network) |
| `api` | the cloud's Application Programming Interface (API): moto, a mock of the real API that stores objects, and `cloudsync`, which builds the lab's network from them | `10.250.0.5` |
| `vra`, `vrb` | the VPC routers of `vpc-app` and `vpc-data` | |
| `rsa`, `rsb` | each VPC's resolver, built by `cloudsync` | `10.20.0.2`, `10.30.0.2`, and `169.254.169.253` in each VPC |
| `app1` | a VM in `vpc-app`, subnet `app` | `10.20.1.10` |
| `db1` | a VM in `vpc-data`, subnet `data` | `10.30.1.10` |
| `pubdns` | the lab's stand-in for the Internet's DNS | `10.250.0.53`, `203.0.113.53` |
| `hub`, `inet`, `onprem1` | transit gateway, the Internet, the data center's router | |
| `dcdns`, `lan1` | the data center's DNS server and a server that uses it | `192.168.20.53`, `192.168.10.10` |
| `svc`, `ctrl` | services of the last lab (idle here); the control network bridge | |

## Concepts for this lab

**A resolver comes with every VPC.** You never install a DNS server for a VM in AWS. The Route 53 VPC Resolver, also called the Amazon DNS server or AmazonProvidedDNS, is built into each Availability Zone. (It was called Route 53 Resolver until Route 53 Global Resolver was introduced, and the Amazon VPC User Guide still uses the old name: Route 53 Developer Guide, *What is Route 53 VPC Resolver?*)

A VM reaches it at `169.254.169.253` or at the VPC's primary range plus two: `10.20.0.2` for `vpc-app` (Amazon VPC, *Understanding Amazon DNS*).

It answers only recursive queries, the kind that ask for a finished answer. Security groups and network access control lists (ACLs) can't filter traffic to or from it, so a VM's lookups don't depend on its firewall rules.

**What the resolver lacks.** This lab starts from a resolver that just works, but answers only from what the
provider knows until you give it a zone of your own.

**The VPC's two DNS switches.** `enableDnsSupport` decides whether queries to the Amazon DNS server succeed at all; it defaults to true (Amazon VPC, *Understanding Amazon DNS*). `enableDnsHostnames` decides whether instances get public DNS hostnames; it defaults to false unless the VPC is a default VPC (same page).

Private hosted zones and the private names of interface endpoints (a later lab) need both set to true (Amazon VPC, *Understanding Amazon DNS*).

In OpenTofu they are the `aws_vpc` arguments `enable_dns_support` and `enable_dns_hostnames`, with the same defaults (Terraform AWS provider, *aws_vpc*). `network.tf` sets both true for `vpc-app` and leaves `vpc-data` at the defaults: support on, hostnames off.

**A private hosted zone.** A zone of records that answers only inside the VPCs you associate with it, without exposing anything on the Internet (Amazon VPC, *Understanding Amazon DNS*). A VPC that isn't associated never sees it: its resolver treats the name as public.

In OpenTofu an `aws_route53_zone` with a `vpc` block is private, and the block associates its first VPC. A second VPC can join with a `vpc` block of its own, or with a separate `aws_route53_zone_association` (`zone_id`, `vpc_id`).

The provider can't manage one zone both ways at once, or plans show a perpetual difference, unless the zone ignores changes to its `vpc` blocks with a `lifecycle` block (Terraform AWS provider, *aws_route53_zone_association*). Task 1 adds that `lifecycle` block up front, so Task 2 can use the association resource.

**Where the lab differs from AWS.**

| In AWS | In this lab |
|---|---|
| the resolver runs on the provider's hosts in each zone | one node per VPC, `rsa` and `rsb`: Unbound and NSD, configured by `cloudsync` from what the API holds. Each logs its commands in `/var/log/cloudsync.log` |
| public names are resolved on the Internet | `rsa` and `rsb` ask `pubdns`, the lab's whole Internet; any other name is NXDOMAIN ("no such name") |
| the API is Route 53 | moto, a mock of the AWS API: it stores zones and records and moves no packets |

## Part 1 — The resolver at base + 2, and a private zone

**Why.** `app1` needs a name for the billing service that works for Kestrel's VMs and is nowhere on the Internet.

**How.** First find the resolver. `/etc/resolv.conf` on a VM names its DNS server: in AWS the default DHCP options set hands out AmazonProvidedDNS, and here the lab sets it the same way.

```bash on:app1
cat /etc/resolv.conf
dig api.cloud.corp.example
```

```text
nameserver 10.20.0.2
;; ->>HEADER<<- opcode: QUERY, status: NXDOMAIN, id: 35504
;; SERVER: 10.20.0.2#53(10.20.0.2) (UDP)
```

(`resolv.conf` and two lines of `dig`'s output, from a capture; the rest of `dig`'s output is left out.) `dig` asks the server in `resolv.conf`, `10.20.0.2`, and prints the whole answer: the `status:` line says `NXDOMAIN`, and the `SERVER:` line shows who answered. No private zone holds the name yet, so the resolver asked public DNS, which has never heard of it.

```show
title: "A name only one VPC can see"
text: "Simulated: app1 in vpc-app and db1 in vpc-data ask for api.cloud.corp.example, before and after a private zone is associated with vpc-app."
simplifies: "The VPC routers are left out: each VM talks straight to its VPC's resolver. moto and cloudsync are one step, drawn as the zone appearing in rsa."
stage:
  nodes:
    app1: {at: [60, 60], kind: host, label: "app1 10.20.1.10"}
    db1: {at: [60, 260], kind: host, label: "db1 10.30.1.10"}
    rsa: {at: [360, 60], kind: server, label: "rsa 10.20.0.2"}
    rsb: {at: [360, 260], kind: server, label: "rsb 10.30.0.2"}
    pub: {at: [680, 160], kind: cloud, label: "pubdns"}
  links: [app1-rsa, db1-rsb, rsa-pub, rsb-pub]
tables:
  "A api.cloud.corp.example":
    columns: [asker, answer, from]
    rows: []
simulate:
  - caption: "Before the zone: rsa has no private zone for the name, asks the Internet's DNS and gets NXDOMAIN."
    send: [{path: [app1, rsa, pub], label: "A api?"}, {path: [pub, rsa, app1], label: "NXDOMAIN", color: "#c92a2a", at: 1.6}]
    tables: {"A api.cloud.corp.example": {set: [["app1, before", "NXDOMAIN", "public DNS"]]}}
  - caption: "You create cloud.corp.example with a vpc block for vpc-app. cloudsync loads it into rsa. app1's next query is answered from the zone."
    send: [{from: app1, to: rsa, label: "A api?"}, {from: rsa, to: app1, label: "10.20.1.10", color: "#2b8a3e", at: 0.9}]
    tables: {"A api.cloud.corp.example": {set: [["app1, after", "10.20.1.10", "private zone"]]}}
  - caption: "db1 asks rsb. vpc-data isn't associated with the zone, so rsb still asks public DNS: NXDOMAIN."
    send: [{path: [db1, rsb, pub], label: "A api?"}, {path: [pub, rsb, db1], label: "NXDOMAIN", color: "#c92a2a", at: 1.6}]
    tables: {"A api.cloud.corp.example": {set: [["db1", "NXDOMAIN", "public DNS"]]}}
```

**Predict.** After Task 1, what does `app1` get from `169.254.169.253`, which isn't in any of its subnets? And what does `db1` get?

**Task 1.** On `ctl`, create `/root/cloud/dns.tf` with a private hosted zone `cloud.corp.example` associated with `vpc-app` and an `A` record `api.cloud.corp.example` → `10.20.1.10`, then apply.

```bash on:ctl
cat > /root/cloud/dns.tf <<'TF'
# A private hosted zone: the vpc block makes it private and associates it with vpc-app. vpc-data is added by an
# aws_route53_zone_association (Task 2), so OpenTofu must not undo that on the next apply.
resource "aws_route53_zone" "cloud" {
  name = "cloud.corp.example"
  vpc {
    vpc_id = aws_vpc.app.id
  }
  lifecycle {
    ignore_changes = [vpc]
  }
}

resource "aws_route53_record" "api" {
  zone_id = aws_route53_zone.cloud.zone_id
  name    = "api.cloud.corp.example"
  type    = "A"
  ttl     = 300
  records = ["10.20.1.10"]
}
TF
cd /root/cloud && tofu apply
```

`name` is the zone's domain. `vpc_id = aws_vpc.app.id` refers to the VPC in `network.tf`; OpenTofu fills in its identifier. `lifecycle { ignore_changes = [vpc] }` tells OpenTofu not to compare the zone's VPC list with this file, so associations made elsewhere stay.

The record names its zone by `zone_id`, then the full `name`, the `type`, a `ttl` (time to live, in seconds: how long resolvers may keep the answer; 300 is this lab's value) and `records`, the values. `tofu apply` prints the plan and waits: type `yes`.

Read what the API holds, then ask both addresses:

```bash on:ctl
cloud-show dns
```

```bash on:app1
dig +short @10.20.0.2 api.cloud.corp.example
dig +short @169.254.169.253 api.cloud.corp.example
```

`@` picks the server to ask; `+short` prints only the answer. Both print `10.20.1.10`: the two addresses are the same resolver. On `rsa`, `tail /var/log/cloudsync.log` shows what `cloudsync` did with your zone.

```quiz
question: "vpc-app is 10.20.0.0/16. Which two addresses reach its resolver from app1?"
choices:
  - text: "10.20.0.2 and 169.254.169.253"
    correct: true
    why: "AWS puts the resolver at the VPC's primary range plus two and at the link-local 169.254.169.253."
  - text: "10.20.1.1 and 10.20.0.53"
    why: "10.20.1.1 is the subnet's router; nothing is defined at .53."
  - text: "168.63.129.16 only"
    why: "That is Azure's address for its DNS and platform services."
```

<details class="deeper"><summary>Going deeper: why a link-local address, and what "not visible on the network" means</summary>

`169.254.0.0/16` is the IPv4 link-local block: addresses that mean something only on the link they are used on, which routers must not forward (Request for Comments (RFC) 3927, *Dynamic Configuration of IPv4 Link-Local Addresses*). AWS uses one for the resolver so that every instance can reach it at the same address, whatever its VPC's range.

AWS adds that queries to the link-local address are carried to the resolver privately and are not visible on the network, and that in an IPv6-only subnet `169.254.169.253` still works as long as the DHCP options set names AmazonProvidedDNS (Amazon VPC, *Understanding Amazon DNS*). Link-local addresses also carry the instance metadata service and the time service, which share one packet-rate limit with the resolver (the primer's Part 7).

The lab can't hide packets in a hypervisor: `rsa` is a container on a link, and the address is configured on it so `app1` can reach it. Run `ip route get 169.254.169.253` on `app1` to see which way the lab sends it. That is a stand-in for AWS's private path, not a copy of it.

</details>

```quiz
question: "A VPC's DHCP options set names a custom DNS server, 10.20.5.53, instead of AmazonProvidedDNS. What do its VMs ask by default, and can that server still use the VPC's private zones?"
choices:
  - text: "They ask 10.20.5.53; that server can still forward to the VPC resolver at base + 2 or 169.254.169.253, which answers the private zones"
    correct: true
    why: "The options set only changes what VMs are told to ask. The VPC resolver is still there for anything in the VPC, including a DNS server that forwards to it."
  - text: "They ask 10.20.5.53, and the VPC's private zones stop working everywhere in the VPC"
    why: "The zones still answer through the VPC resolver; only the VMs no longer ask it directly."
  - text: "They still ask the VPC resolver: the options set can't change it"
    why: "The DHCP options set is exactly what tells instances which DNS servers to use."
```

## Part 2 — A second VPC joins the zone

**Why.** The analytics job on `db1` must call the billing service by its name too.

**How.** A VPC sees a private zone only when it is associated with it and has both DNS attributes on. `vpc-data` has neither yet. The association is a separate resource, so the zone's owner can add VPCs without touching the zone itself.

```bash on:ctl
cloud-show vpc
```

```bash on:db1
dig +short api.cloud.corp.example
```

`cloud-show vpc` prints each VPC's two DNS attributes: `vpc-data` has `enableDnsHostnames false`. `db1` gets nothing: its resolver answers NXDOMAIN.

```show
title: "Two conditions for a private answer"
text: "Simulated: db1 asks for api.cloud.corp.example while vpc-data gains the association, then the DNS hostnames attribute."
simplifies: "The resolver's decision is shown as a table; cloudsync's passes and the agent's commands are one step each."
stage:
  nodes:
    db1: {at: [60, 160], kind: host, label: "db1 10.30.1.10"}
    rsb: {at: [360, 160], kind: server, label: "rsb 10.30.0.2"}
    zone: {at: [660, 160], kind: server, label: "zone cloud.corp.example"}
  links: [db1-rsb, rsb-zone]
tables:
  "vpc-data and the zone":
    columns: [associated, DNS hostnames, db1 gets]
    rows: [["no", "false", "NXDOMAIN"]]
simulate:
  - caption: "Associated, but enableDnsHostnames is still false: the private zone isn't used, and the answer stays public."
    send: [{from: db1, to: rsb, label: "A api?"}, {from: rsb, to: db1, label: "NXDOMAIN", color: "#c92a2a", at: 0.9}]
    tables: {"vpc-data and the zone": {set: [["yes", "false", "NXDOMAIN"]]}}
  - caption: "Both attributes true and associated: rsb answers from the zone."
    send: [{path: [db1, rsb, zone], label: "A api?"}, {path: [zone, rsb, db1], label: "10.20.1.10", color: "#2b8a3e", at: 1.6}]
    tables: {"vpc-data and the zone": {set: [["yes", "true", "10.20.1.10"]]}}
```

**Predict.** You associate the zone with `vpc-data` but forget the attribute. What does `db1` get, and where would you look first?

**Task 2.** On `ctl`, turn on DNS hostnames for `vpc-data` in `network.tf`, associate the zone with `vpc-data`, and apply.

```bash on:ctl
cd /root/cloud
python3 - <<'PY'
import re
p = "network.tf"
s = open(p).read()
s = re.sub(r'(cidr_block           = "10\.30\.0\.0/16"\n  enable_dns_support   = true\n  enable_dns_hostnames = )false', r'\1true', s)
open(p, "w").write(s)
PY
cat > dns-data.tf <<'TF'

# vpc-data joins the zone: its VMs now get the private answers too
resource "aws_route53_zone_association" "cloud_data" {
  zone_id = aws_route53_zone.cloud.zone_id
  vpc_id  = aws_vpc.data.id
}
TF
tofu apply
```

The Python lines change `enable_dns_hostnames = false` to `true` in `vpc-data`'s block only; editing the file in `vi` does the same. `aws_route53_zone_association` takes the zone's `zone_id` and the `vpc_id` to add. The plan shows one VPC changed in place and one association added. Check again:

```bash on:db1
dig +short api.cloud.corp.example
```

It prints `10.20.1.10`. The name answers, but `db1` can't reach that address: `vpc-data` has no attachment. DNS and routing are separate decisions.

```quiz
question: "A private zone is associated with vpc-data, but vpc-data still has enableDnsHostnames false. What does db1 get for a name in the zone?"
choices:
  - text: "Not the private zone's answer, because a private zone needs both DNS attributes true"
    correct: true
    why: "AWS requires enableDnsHostnames and enableDnsSupport true before a VPC uses its private hosted zones; in this lab, rsb then treats the name as public."
  - text: "The private answer, because the association is enough"
    why: "The association is one of two conditions."
  - text: "No answer at all, because DNS is off in the VPC"
    why: "enableDnsSupport is still true, so the resolver answers; only the private zone isn't used."
```

## Three clouds compared

| | AWS | Azure | Google Cloud | This lab |
|---|---|---|---|---|
| the built-in resolver | Route 53 VPC Resolver, `169.254.169.253` and VPC base + 2 | Azure-provided DNS at `168.63.129.16` | the metadata server, `169.254.169.254` | `rsa`/`rsb` at base + 2 and `169.254.169.253` |
| a zone only some networks see | private hosted zone, associated with VPCs | private DNS zone, linked to virtual networks | private zone, authorized for VPC networks | private hosted zone in the API |
| adding a network | zone association | virtual network link | add the network to the zone | `aws_route53_zone_association` |

## Summary

- Every VPC has a resolver that you never install; a VM reaches it at the VPC's base address plus two or at one link-local address that is the same in every VPC.
- Security groups and network ACLs can't filter the traffic between a VM and that resolver.
- A private hosted zone answers only inside the VPCs you associate with it; to any other VPC the name is just a public name.
- You made a private zone with one record in OpenTofu, and the VM in the billing VPC then got the private answer from both resolver addresses.
- A VPC uses a private zone only when it is associated with the zone and both of its DNS attributes are true.
- You gave the second VPC the DNS hostnames attribute and an association, and its VM got the same private answer.
- A name that resolves is not a path: the second VPC's VM learned the address but could not reach it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| VPC resolver | the DNS resolver the cloud provides in every VPC, also called AmazonProvidedDNS | Concepts for this lab |
| Base plus two | the VPC's primary address range plus two, one of the resolver's addresses | Concepts for this lab |
| Link-local address | an address that means something only on its own link and that routers must not forward | Part 1 |
| DNS support attribute | the VPC switch that decides whether queries to the resolver succeed at all; on by default | Concepts for this lab |
| DNS hostnames attribute | the VPC switch for public DNS hostnames, which private zones also need; off by default | Concepts for this lab |
| Private hosted zone | a zone of records that answers only inside the VPCs associated with it | Concepts for this lab |
| Zone association | the tie between a private zone and a VPC, which lets that VPC use the zone | Part 2 |
| DHCP options set | the VPC setting that tells VMs which DNS server to ask | Part 1 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check cloud-dns-resolve-vpc-resolver
```

## Security lens

- **Private is not secret from your own VMs.** Every VM in an associated VPC can read every record in the zone. Keep names whose existence is sensitive out of zones shared with many VPCs.
- **An association is a trust decision.** Associating a zone lets that VPC's VMs follow your names; the zone's owner decides where they go. Limit who may change records and associations as tightly as who may change route tables.
- **The resolver isn't filtered by security groups.** You can't block a VM's lookups with a security group or network ACL, so a compromised VM can always query. Watch DNS queries in the resolver's logs instead (the lab's `rsa` logs them to `/var/log/unbound-*.log`).

## Further consideration

1. `db1` now resolves a name it can't reach. Would you rather it got NXDOMAIN? What would you change?
2. You have 40 VPCs that need the zone. Would you write 40 association resources, a `for_each`, or something else?
3. Why does the resolver also listen on a link-local address, `169.254.169.253`, when base + 2 works?

## Reference

- [Route 53 Developer Guide, *What is Route 53 VPC Resolver?*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/resolver.html): the current name, formerly Route 53 Resolver (Concepts)
- [RFC 3927, *Dynamic Configuration of IPv4 Link-Local Addresses*](https://www.rfc-editor.org/rfc/rfc3927.html): 169.254.0.0/16, not forwarded by routers (Part 1 fold)
- [Amazon VPC User Guide, *DHCP option sets in Amazon VPC*](https://docs.aws.amazon.com/vpc/latest/userguide/VPC_DHCP_Options.html): AmazonProvidedDNS or your own servers (Part 1 quiz)
- [Amazon VPC User Guide, *DHCP option set concepts*](https://docs.aws.amazon.com/vpc/latest/userguide/DHCPOptionSetConcepts.html): each VPC uses the Region's default option set unless you associate another; its DNS server is always AmazonProvidedDNS (Introduction)
- [Amazon VPC User Guide, *Understanding Amazon DNS*](https://docs.aws.amazon.com/vpc/latest/userguide/AmazonDNS-concepts.html): the resolver's names and addresses, recursive queries only, not filtered by security groups or network ACLs, queries to the link-local address carried privately, the two DNS attributes, their defaults and when both must be true, private hosted zones (Introduction, Concepts, Parts 1 and 2, Security lens)
- [Route 53 Developer Guide, *Considerations when working with a private hosted zone*](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/hosted-zone-private-considerations.html): both attributes required for private zones (Part 2)
- [Terraform AWS provider, *aws_vpc*](https://github.com/hashicorp/terraform-provider-aws/blob/main/website/docs/r/vpc.html.markdown): `enable_dns_support` (default true), `enable_dns_hostnames` (default false) (Concepts)
- [Terraform AWS provider, *aws_route53_zone*](https://github.com/hashicorp/terraform-provider-aws/blob/main/website/docs/r/route53_zone.html.markdown) and [*aws_route53_zone_association*](https://github.com/hashicorp/terraform-provider-aws/blob/main/website/docs/r/route53_zone_association.html.markdown): the `vpc` block, the association's `zone_id` and `vpc_id`, the perpetual difference and `ignore_changes` (Concepts, Tasks 1 and 2)
- [Microsoft Learn, *What is IP address 168.63.129.16?*](https://learn.microsoft.com/en-us/azure/virtual-network/what-is-ip-address-168-63-129-16) and [*Virtual network links*](https://learn.microsoft.com/en-us/azure/dns/private-dns-virtual-network-links) (comparison)
- [Cloud DNS, *DNS zones overview*](https://docs.cloud.google.com/dns/docs/zones/zones-overview) (comparison)
- [moto, Route 53 coverage](https://docs.getmoto.org/en/latest/docs/services/route53.html) (Concepts)
