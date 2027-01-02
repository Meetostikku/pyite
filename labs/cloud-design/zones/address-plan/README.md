# The address plan as code: ranges that can't overlap

## Introduction

**Where the module stands.** `cloud-design-primer` told this module's story: one Virtual Private Cloud (VPC)
grows into many, and the address ranges are the one decision that can't be redone (its Part 3). This is the first
hands-on lab of the module, and it takes that plan off paper.

**What it is.** An address plan is the written list of which range of Internet Protocol (IP) addresses goes to which region, environment, VPC and
subnet, with the ranges kept spare for growth. Here it is written as code: an OpenTofu module that hands out every
range from one block, and refuses an overlap before anything is applied.

**Where it came from: CIDR.** Before Classless Inter-Domain Routing (CIDR), addresses came in fixed classes. In the late 1980s, demand for new network numbers, "particularly in the Class B space", grew at what looked like an exponential rate. In November 1991 the Internet Engineering Task Force (IETF) set up the Routing and Addressing group. It met in January 1992 and expected two problems to become critical "sometime between 1993 and 1995": running out of Class B networks, and routing tables too large to manage ([Request for Comments (RFC) 4632 §2](https://www.rfc-editor.org/rfc/rfc4632.html#section-2)). CIDR was the answer, published in September 1993 by V. Fuller, T. Li, J. Yu and K. Varadhan ([RFC 1519](https://www.rfc-editor.org/rfc/rfc1519.html)). It was meant to buy time, not to solve the eventual exhaustion of 32-bit addresses.

The current CIDR document, RFC 4632, is from August 2006, by V. Fuller of Cisco Systems and T. Li of Tropos Networks; it tells this history ([RFC 4632](https://www.rfc-editor.org/rfc/rfc4632.html)).

**Where it came from: planning tools.** When Amazon Web Services (AWS) launched its own planning service, VPC IP Address Manager (IPAM), on December 1, 2021, it described the usual tools as spreadsheets, home-grown tools and scripts, where an unnoticed error can lead to address conflicts and downtime ([Roberts, 2021](https://aws.amazon.com/blogs/aws/network-address-management-and-auditing-at-scale-with-amazon-vpc-ip-address-manager/)).

**Where it came from: `tofu test`.** The test command is as old as OpenTofu's first stable release, 1.6.0, of January 10, 2024, which listed it first among its new features, for authors who want to test their modules ([OpenTofu, 2024](https://opentofu.org/blog/opentofu-is-going-ga/)). OpenTofu itself is a fork of Terraform, made public in September 2023 after HashiCorp moved Terraform from an open source license to the Business Source License ([OpenTofu, 2023](https://opentofu.org/blog/the-opentofu-fork-is-now-available/)).

**Where it's used today.** Two of the providers offer a managed service for this job: AWS's IPAM pools plan,
track and monitor addresses and allocate ranges to VPCs ([AWS, *What is IPAM?*](https://docs.aws.amazon.com/vpc/latest/ipam/what-it-is-ipam.html)),
and Azure Virtual Network Manager's IP address management pools assign nonoverlapping ranges ([Microsoft Learn,
*IP address management in Azure Virtual Network Manager*](https://learn.microsoft.com/en-us/azure/virtual-network-manager/concept-ip-address-management)).
This lab compares them with its own module at the end.

**Where this lab fits.** This is the first lab of the `zones` series, after the two readings `cloud-design-primer`
and `reading-under-the-hood`. It builds `vpc-prod` over two zones from the plan; `availability-zones` then puts a
load balancer in front of it and takes a zone down, and `ipv6-dual-stack`, `overlapping-ranges` and
`overlay-hosts` follow.

## Scenario

Halden Outfitters is moving to AWS. The first VPC is easy; by the tenth, teams who pick ranges one at a time end up with the same `10.0.0.0/16` again and again.

It has happened once already: the two web shops Halden bought last year came with VPCs `vpc-x` and `vpc-y`, both on `10.0.0.0/16`, which is also a part of the data center's `10.0.0.0/12`.

Your job: write the address plan before anyone builds on it, as an OpenTofu module that hands out every region's, environment's and zone's range from one block and refuses any overlap before a single resource is applied. Then prove the module with `tofu test`, build the production VPC `vpc-prod` from its outputs across two availability zones, and give the two inherited VPCs routable ranges inside the plan.

| Node | Role | Addresses |
|---|---|---|
| `ctl` | you: OpenTofu in `/root/cloud`, `cloud-show` | `10.250.0.10` on the provider's control network |
| `api` | the cloud's Application Programming Interface (API): [moto](https://docs.getmoto.org/en/latest/index.html), a mock of AWS, and cloudsync, which turns what the API holds into Linux settings on the nodes | `10.250.0.5` |
| `vrouter` | `vpc-prod`'s VPC router, run by the cloud | `eth1` toward zone a, `eth2` toward zone b |
| `za`, `zb` | zone hosts: the stand-ins for availability zones `us-east-1a` and `us-east-1b` | a plain bridge each |
| `web1` | a web server in `vpc-prod`'s subnet `a-private`, zone `us-east-1a` | `10.32.0.10`, once your code creates its network interface |
| `web2` | a web server in `b-private`, zone `us-east-1b` | `10.32.16.10`, the same way |

## Before you start

- `cloud-design-primer`: accounts, environments, regions and zones, and Part 3, why the address plan is the hardest thing to change later. This lab is the plan written down.
- `auto-opentofu`: `tofu init`, `plan`, `apply`, state and modules, if they are new to you.
- The Cloud foundations module: route tables, security groups and network interfaces in a VPC.
- `basics`, subnetting: what a prefix length is and how many addresses a `/24` holds.

The lab starts with `/root/cloud` holding the provider settings (`providers.tf`) and the two inherited VPCs (`legacy.tf`), applied once. Nothing of `vpc-prod` exists yet.

## Concepts for this lab

**The one decision you can't take back.** Route tables, gateways and security groups can all be changed later. Address ranges can't, not cheaply. A range is written in CIDR notation, `address/prefix-length` (RFC 4632): `10.32.0.0/16` is every address whose first 16 bits match `10.32`.

AWS says of a VPC's ranges, "You cannot increase or decrease the size of an existing CIDR block", and "you cannot disassociate the CIDR block with which you originally created the VPC" ([*VPC CIDR blocks*](https://docs.aws.amazon.com/vpc/latest/userguide/vpc-cidr-blocks.html)).

And ranges that overlap can't be joined directly: "You cannot create a VPC peering connection between VPCs that have matching or overlapping IPv4 or IPv6 CIDR blocks" ([*VPC peering basics*](https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-basics.html)).

So the plan comes first, on paper or, here, in code, before the first VPC.

**Private ranges, and Halden's split.** AWS recommends "a CIDR block from the private IPv4 address ranges", the three IP version 4 ranges of RFC 1918: `10.0.0.0/8`, `172.16.0.0/12` and `192.168.0.0/16`. Halden's data center already uses `10.0.0.0/12` (`10.0.0.0` to `10.15.255.255`).

The cloud gets a block of its own of the same size, `10.32.0.0/12` (`10.32.0.0` to `10.47.255.255`), which overlaps nothing the company has. Everything in the cloud comes out of that one block, so one route for `10.32.0.0/12` in the data center reaches every VPC the plan will ever have.

**Why CIDR works this way.** Before CIDR (RFC 4632), addresses came in fixed Class A (/8), Class B (/16) and Class C (/24) sizes. RFC 4632 says a Class C was too small for most organizations and a Class B too large, and that routing tables were growing faster than routers could handle.

CIDR lets you split on any bit boundary and aggregate contiguous blocks back into one shorter summary route.

Here, reserving one contiguous /12 for the whole cloud and one /13 per region buys hierarchical summarization—your on-premises routers hold one summary route per region instead of one per VPC—at the trade-off of leaving spare /16s idle today so you never have to renumber later.

**Cutting a block, one bit at a time.** Each extra bit of prefix length halves a range. The plan uses that to give each level of the organization a fixed share:

| Level | Prefix | How many | Addresses each | In this plan |
|---|---|---|---|---|
| the cloud | `/12` | 1 | 1,048,576 | `10.32.0.0/12` |
| a region | `/13` (1 more bit) | 2 | 524,288 | `us-east-1` `10.32.0.0/13`, `us-west-2` `10.40.0.0/13` |
| an environment's VPC in a region | `/16` (3 more bits) | 8 per region | 65,536 | `us-east-1` prod `10.32.0.0/16`, staging `10.33.0.0/16`, dev `10.34.0.0/16`; `10.35` to `10.39` spare |
| a private subnet in a zone | `/20` (4 more bits) | 16 per VPC | 4,096 | prod zone a `10.32.0.0/20`, zone b `10.32.16.0/20`, zone c `10.32.32.0/20` |
| a public subnet in a zone | `/24` (8 more bits) | 256 per VPC | 256 | numbers 240, 241, 242: `10.32.240.0/24` to `10.32.242.0/24` |

<details class="deeper"><summary>Going deeper: why these sizes</summary>

A `/16` is the largest VPC range AWS allows (the allowed sizes run "between a `/16` netmask (65,536 IP addresses)" and a "/28 netmask (16 IP addresses)"), so a VPC never needs more than its own `/16`.

Private subnets, where the servers live, get big `/20`s; public subnets hold little more than load balancer nodes and gateways, so a `/24` is plenty. The public `/24`s are taken from the top of the VPC (numbers 240 and up, inside the sixteenth `/20`), so they can never collide with the private `/20`s counting up from the bottom.

</details>

**Five addresses that are never yours.** AWS reserves five addresses in every subnet: the network address, the base plus one "for the VPC router", the base plus two for the Domain Name System (DNS) resolver, the base plus three "for future use", and the last address, the broadcast address ("We do not support broadcast in a VPC", AWS adds).

So a `/20` gives virtual machines (VMs) 4,096 − 5 = 4,091 addresses, and a `/24` 256 − 5 = 251 ([*Subnet CIDR blocks*](https://docs.aws.amazon.com/vpc/latest/userguide/subnet-sizing.html)). The same page sets a subnet's size "between a `/28` netmask and `/16` netmask". Other clouds keep a few too (see the comparison at the end).

**A subnet lives in one zone.** "Each subnet must reside entirely within one Availability Zone and cannot span zones" ([*Subnets for your VPC*](https://docs.aws.amazon.com/vpc/latest/userguide/configure-subnets.html)). That is why the plan gives each zone its own range in every VPC: to spread servers over two zones you need at least two subnets.

<details class="deeper"><summary>Going deeper: zone names and zone IDs</summary>

The zone name `us-east-1a` is your account's name for a zone, and AWS maps "the physical Availability Zones randomly to the Availability Zone names", so `us-east-1a` "might not represent the same physical location" in another account. The zone ID, such as `use1-az1`, is the same everywhere ([*Availability Zone IDs for your AWS resources*](https://docs.aws.amazon.com/ram/latest/userguide/working-with-az-ids.html)). The plan uses the letters, because that is what `aws_subnet` takes.

</details>

**An address plan as a module with no resources.** An OpenTofu module is a folder of `.tf` files that another configuration calls with `module` and some inputs. Ours creates nothing in the cloud: it is arithmetic on ranges, done by three built-in functions, whose results it hands back as outputs.

Because it creates nothing, it can be planned, applied and tested quickly, and the same module can feed every VPC's code.

| Function | Does | Example from this plan |
|---|---|---|
| `cidrsubnet(prefix, newbits, netnum)` | makes `prefix` `newbits` bits longer and returns the range numbered `netnum` (0 is the first) | `cidrsubnet("10.32.0.0/12", 1, 1)` is `10.40.0.0/13` |
| `cidrhost(prefix, hostnum)` | the address numbered `hostnum` inside `prefix` (0 is the network address itself) | `cidrhost("10.32.16.0/20", 10)` is `10.32.16.10` |
| `cidrcontains(prefix, address)` | `true` if `address` (or a whole range) lies inside `prefix` | `cidrcontains("10.0.0.0/12", "10.32.0.0")` is `false` |

The OpenTofu documentation says `newbits` is "the number of additional bits with which to extend the prefix", and `netnum` a number "with no more than `newbits` binary digits": with 3 new bits, 0 to 7.

<details class="deeper"><summary>Going deeper: how the module finds an overlap</summary>

Two CIDR ranges either have no address in common, or one lies wholly inside the other: a range is a block of a power-of-two size that starts on a multiple of its size, so two of them can't half-overlap. So one test per pair is enough: does either range hold the other's first address? That is `cidrcontains(a, cidrhost(b, 0)) || cidrcontains(b, cidrhost(a, 0))`.

</details>

**Refuse or warn: three kinds of condition.** OpenTofu can check a configuration's values in three places, and they differ in what happens when the check fails.

Choosing the right one matters in production: turning a capacity reminder into a hard error blocks an urgent fix, while turning an overlap test into a soft warning lets a broken CIDR slip straight into AWS.

| Where | Written as | When it fails |
|---|---|---|
| an input variable | a `validation` block in the `variable` | an error: the value is refused |
| an output (or a resource) | a `precondition` block | an error that stops the plan; for an output, it prevents "saving an invalid new output value" |
| anywhere in the module | a `check` block with `assert`s | a warning: "A failed assertion reports a warning without halting the ongoing operation" |

Each takes a `condition` (an expression that must be `true`) and an `error_message`. A check block runs "as the last step of a plan or apply".

The plan's overlap test belongs in a precondition, because an overlapping plan must never be applied; a check suits advice, such as "this region is running out of spare ranges", that should not stop anyone today.

**Testing a module: `tofu test`.** A test file ends in `.tftest.hcl`. Each `run` block "runs either `tofu apply` or `tofu plan` and then evaluates all `assert` blocks". A run can also list, in `expect_failures`, the custom conditions it *expects* to fail; the docs say this covers preconditions, postconditions and variable validation rules, not problems a provider detects. That is how you test that a module refuses bad input.

<details class="deeper"><summary>What the lab simplifies</summary>

The cloud is moto, a mock of the AWS API, on `api`; OpenTofu's AWS provider talks to it instead of AWS, with placeholder keys. cloudsync reads what the API holds and programs the lab's nodes: `vrouter` plays the VPC router, `za` and `zb` play the two zones, and a VM gets its address once its network interface exists in the API.

Real AWS picks zone hardware, the router and the DNS resolver for you; here they are containers. The address plan itself is exactly what you would write for AWS: nothing in the module is specific to the lab.

</details>

## Part 1 — The plan as an OpenTofu module

**Why.** An address plan in a spreadsheet is a list that people copy from, and copy wrong. In code, every VPC takes its range from one place, and the code can refuse a plan that overlaps before anything is built.

**What it buys us, and the trade-off.** Computing ranges from one root block with CIDR arithmetic eliminates octet-boundary typos and guarantees every generated VPC sits inside its region's summary block.

The trade-off of deriving ranges from list positions is order sensitivity: because each environment gets its /16 from its index in the list, appending a new environment at the end is safe, whereas inserting one in the middle or reordering the list shifts every later VPC's range and would force OpenTofu to destroy and recreate live VPCs.

Production plans either treat the list as append-only or pin each environment to an explicit integer slot.

**How.** The module lives in `/root/cloud/modules/address-plan`, in the usual three files, and `plan.tf` calls it with Halden's values.

`variables.tf` declares the inputs:

| Input | Type | Halden's value | Validation |
|---|---|---|---|
| `cloud_block` | `string` | `10.32.0.0/12` | must be a valid IPv4 range and a `/12` |
| `regions` | `list(string)` | `["us-east-1", "us-west-2"]` | one or two: a `/12` holds two `/13`s |
| `environments` | `list(string)` | `["prod", "staging", "dev"]` | at most eight: a `/13` holds eight `/16`s |
| `zones` | `list(string)` | `["a", "b", "c"]` (also the default) | |
| `reserved` | `map(string)` | `{ datacenter = "10.0.0.0/12" }` | ranges outside the plan that nothing may overlap |
| `extra` | `map(string)` | `{}` for now (Part 4 fills it) | ranges given out by hand that must fit with the rest |

`main.tf` does the arithmetic in `locals` (named values, worked out once):

| Local | Holds | Worked out as |
|---|---|---|
| `region_blocks` | each region's `/13` | region number `i`: `cidrsubnet(var.cloud_block, 1, i)` |
| `vpcs` | each VPC's `/16`, named `<region>-<environment>`, such as `us-east-1-prod` | environment number `j` in its region: `cidrsubnet(block, 3, j)` |
| `subnets` | per VPC and zone, a private `/20` and a public `/24` | zone number `z`: `cidrsubnet(cidr, 4, z)` and `cidrsubnet(cidr, 8, 240 + z)` |
| `overlaps` | every pair of ranges (VPCs, `extra`, `reserved`) that share an address, as text | the test from the Concepts, for each pair |

`outputs.tf` hands back `vpcs` (with the `extra` ranges), `subnets` and `usable`, the addresses a VM can have per subnet size after AWS's five. The precondition sits on `vpcs`, so no caller can read a range from a plan that overlaps.

```show
title: One /12, cut by the module
text: Step through how cidrsubnet hands out Halden's ranges, level by level.
simplifies: Only us-east-1's prod VPC is cut into subnets; staging, dev and us-west-2's VPCs get theirs the same way. us-west-2's staging and dev are left out.
scene:
  type: tree
  from: "cloud-design-zones-address-plan, OpenTofu 1.13.12 (capture run)"
  nodes:
    - {id: rfc, label: "10.0.0.0/8 RFC 1918"}
    - {id: dc, label: "10.0.0.0/12 data center", parent: rfc}
    - {id: cloud, label: "10.32.0.0/12 cloud", parent: rfc}
    - {id: use1, label: "10.32.0.0/13 us-east-1", parent: cloud, hidden: true}
    - {id: prod, label: "10.32.0.0/16 prod", parent: use1, hidden: true}
    - {id: apriv, label: "10.32.0.0/20 a-private", parent: prod, hidden: true}
    - {id: bpriv, label: "10.32.16.0/20 b-private", parent: prod, hidden: true}
    - {id: cpriv, label: "10.32.32.0/20 c-private", parent: prod, hidden: true}
    - {id: apub, label: "10.32.240.0/24 a-public", parent: prod, hidden: true}
    - {id: bpub, label: "10.32.241.0/24 b-public", parent: prod, hidden: true}
    - {id: cpub, label: "10.32.242.0/24 c-public", parent: prod, hidden: true}
    - {id: staging, label: "10.33.0.0/16 staging", parent: use1, hidden: true}
    - {id: dev, label: "10.34.0.0/16 dev", parent: use1, hidden: true}
    - {id: spare, label: "10.35-10.39 spare /16s", parent: use1, hidden: true}
    - {id: usw2, label: "10.40.0.0/13 us-west-2", parent: cloud, hidden: true}
    - {id: wprod, label: "10.40.0.0/16 prod", parent: usw2, hidden: true}
start:
  mark: {dc: {text: reserved, tone: muted}}
simulate:
  - caption: "Two blocks of the same private range, side by side: the data center keeps 10.0.0.0/12, the cloud gets 10.32.0.0/12. They share no address."
  - caption: "One more bit makes two /13s. cidrsubnet(cloud_block, 1, 0) and (.., 1, 1): us-east-1 and us-west-2."
    add: [use1, usw2]
  - caption: "Three more bits make eight /16s per region. Environments 0, 1 and 2 take the first three; the other five stay spare for new teams."
    add: [prod, staging, dev, spare, wprod]
    mark: {spare: {text: room to grow, tone: info}}
  - caption: "Each zone of a VPC gets a private /20 counting up from the bottom: cidrsubnet(vpc, 4, 0), 1 and 2."
    add: [apriv, bpriv, cpriv]
  - caption: "And a public /24 from the top: cidrsubnet(vpc, 8, 240 + zone). The two kinds can never meet."
    add: [apub, bpub, cpub]
  - caption: "Last, the precondition compares every pair of VPC, extra and reserved ranges. None overlaps, so the outputs are saved."
    mark: {cloud: {text: no overlap, tone: ok}, dc: {text: no overlap, tone: ok}}
```

**Predict.** Halden's own example in `tofu console` says `cidrsubnet("10.32.0.0/16", 8, 241)` is `10.32.241.0/24`. What range would zone `c`'s private subnet in `us-west-2`'s dev VPC get? And what would happen if someone added a ninth environment?

**Task 1.** On `ctl`, write the module's three files and `plan.tf`, then run `tofu init` (it has to learn about the new module) and `tofu apply`.

```bash on:ctl
mkdir -p /root/cloud/modules/address-plan
cat > /root/cloud/modules/address-plan/variables.tf <<'TF'
variable "cloud_block" {
  description = "The one range for every cloud network, in no use anywhere else"
  type        = string
  validation {
    condition     = can(cidrnetmask(var.cloud_block)) && endswith(var.cloud_block, "/12")
    error_message = "cloud_block must be a /12: two regions of a /13, each eight /16 VPCs."
  }
}

variable "regions" {
  description = "Regions, in order: the first gets the lower /13"
  type        = list(string)
  validation {
    condition     = length(var.regions) >= 1 && length(var.regions) <= 2
    error_message = "This plan has room for one or two regions."
  }
}

variable "environments" {
  description = "Environments, in order: each gets a /16 in every region"
  type        = list(string)
  validation {
    condition     = length(var.environments) <= 8
    error_message = "A region's /13 holds eight /16s."
  }
}

variable "zones" {
  description = "Zone letters: each gets a /20 for private subnets and a /24 for public ones in every VPC"
  type        = list(string)
  default     = ["a", "b", "c"]
}

variable "reserved" {
  description = "Ranges outside the plan that nothing in it may overlap, such as the data center's"
  type        = map(string)
  default     = {}
}

variable "extra" {
  description = "Ranges given out by hand, outside the pattern, that must fit in with the rest"
  type        = map(string)
  default     = {}
}
TF
cat > /root/cloud/modules/address-plan/main.tf <<'TF'
locals {
  # region i gets the i-th /13 of the /12; environment j the j-th /16 of its region's /13
  region_blocks = { for i, r in var.regions : r => cidrsubnet(var.cloud_block, 1, i) }
  vpcs = merge([for r, block in local.region_blocks :
    { for j, env in var.environments : "${r}-${env}" => cidrsubnet(block, 3, j) }
  ]...)
  # in every VPC, zone z gets the z-th /20 (private) and the /24 number 240 + z (public)
  subnets = { for name, cidr in local.vpcs : name => {
    for z, zone in var.zones : zone => {
      private = cidrsubnet(cidr, 4, z)
      public  = cidrsubnet(cidr, 8, 240 + z)
    }
  } }
  # every pair of ranges that share an address: one range holds the other's first address
  all   = merge(local.vpcs, var.extra, var.reserved)
  names = keys(local.all)
  overlaps = flatten([for i, a in local.names : [
    for j, b in local.names : "${a} ${local.all[a]} overlaps ${b} ${local.all[b]}"
    if j > i && (cidrcontains(local.all[a], cidrhost(local.all[b], 0)) ||
    cidrcontains(local.all[b], cidrhost(local.all[a], 0)))
  ]])
}

# A check only warns: the plan is still valid, but a region has little room left for new teams
check "room_to_grow" {
  assert {
    condition     = length(var.environments) <= 5
    error_message = "${length(var.environments)} environments leave fewer than 3 spare /16s per region."
  }
}
TF
cat > /root/cloud/modules/address-plan/outputs.tf <<'TF'
output "vpcs" {
  description = "Every VPC range of the plan, and the ranges given out by hand"
  value       = merge(local.vpcs, var.extra)
  # a precondition refuses: no plan, no apply, while two ranges overlap
  precondition {
    condition     = length(local.overlaps) == 0
    error_message = "The address plan overlaps: ${join("; ", local.overlaps)}."
  }
}

output "subnets" {
  description = "Per VPC and zone, the private /20 and the public /24"
  value       = local.subnets
}

output "usable" {
  description = "Addresses a VM can have in each subnet size of the plan, after AWS's five reserved ones"
  value       = { private = pow(2, 32 - 20) - 5, public = pow(2, 32 - 24) - 5 }
}
TF
cat > /root/cloud/plan.tf <<'TF'
# Halden Outfitters' address plan: 10.32.0.0/12 for the cloud, the data center keeps 10.0.0.0/12
module "plan" {
  source       = "./modules/address-plan"
  cloud_block  = "10.32.0.0/12"
  regions      = ["us-east-1", "us-west-2"]
  environments = ["prod", "staging", "dev"]
  zones        = ["a", "b", "c"]
  reserved     = { datacenter = "10.0.0.0/12" }
}

output "address_plan" {
  value = module.plan.vpcs
}
TF
cd /root/cloud && tofu init -input=false -no-color && tofu apply -auto-approve -input=false -no-color
```

What each piece means, in the order you meet it:

| Piece | Means |
|---|---|
| `variable "…" { … }` | an input of the module. `description` is for people; `type` is what the caller must pass: `string`, `list(string)` (an ordered list of strings) or `map(string)` (names to strings); `default` makes the input optional |
| `validation { condition, error_message }` | refuses a value: the `condition` must be `true` for every value passed. `can(cidrnetmask(...))` is `true` only if `cidrnetmask` can turn the value into a netmask, that is, if it is a valid IPv4 range; `endswith(..., "/12")` checks the size; `length(...)` counts a list's items |
| `locals { … }` | named values the module works out; you refer to one as `local.<name>` |
| `{ for i, r in var.regions : r => … }` | a `for` expression that builds a map: `i` is each item's number (from 0), `r` the item, `r =>` its key |
| `merge([ … ]...)` | `merge` joins maps into one. The `for` makes a list with one map per region; the three periods `...` expand that list into separate arguments, as the docs put it, "expanded into separate arguments" |
| `"${r}-${env}"` | a string template: the region and environment joined by a dash |
| `flatten([...])`, `keys(...)` | `flatten` turns a list of lists into one list; `keys` lists a map's names, in a fixed (sorted) order |
| `[for ... : "..." if j > i && ...]` | a `for` that keeps only the items whose `if` is `true`; `j > i` compares each pair once and never a range with itself |
| `check "room_to_grow" { assert { … } }` | a warning, not an error: more than five environments leaves fewer than three spare `/16`s per region |
| `output "vpcs" { value, precondition }` | what the module hands back; the precondition must hold before the value is saved, and `join("; ", ...)` lists every overlap in the message |
| `pow(2, 32 - 20) - 5` | 2 to the power 12, less AWS's five: 4,091 |
| `module "plan" { source = "./modules/address-plan" … }` | calls the module from a folder on disk; every other argument is one of its inputs |
| `output "address_plan" { value = module.plan.vpcs }` | passes the module's output on, so `tofu output` can show it |
| `tofu init -input=false` | prepares the folder: finds the provider in the offline mirror and the new module. `-input=false` never stops to ask a question |
| `tofu apply -auto-approve -no-color` | plans and applies without asking for `yes`; `-no-color` prints plain text |

The apply's last lines show the new output and that nothing in the cloud changed (`legacy.tf`'s resources are only refreshed):

```text
Changes to Outputs:
  + address_plan = {
      + us-east-1-dev     = "10.34.0.0/16"
      + us-east-1-prod    = "10.32.0.0/16"
      + us-east-1-staging = "10.33.0.0/16"
      + us-west-2-dev     = "10.42.0.0/16"
      + us-west-2-prod    = "10.40.0.0/16"
      + us-west-2-staging = "10.41.0.0/16"
    }

You can apply this plan to save these new output values to the OpenTofu
state, without changing any real infrastructure.

Apply complete! Resources: 0 added, 0 changed, 0 destroyed.
```

Look at what else the plan produced:

```bash on:ctl
cd /root/cloud && tofu output address_plan
echo 'module.plan.subnets["us-east-1-prod"]' | tofu console
echo 'module.plan.usable' | tofu console
```

`tofu output <name>` prints one output of the root module (the folder you run it in); `tofu console` reads expressions from its input and prints each one's value, with the state and configuration of the folder it runs in.

```text
{
  "us-east-1-dev" = "10.34.0.0/16"
  "us-east-1-prod" = "10.32.0.0/16"
  …
}
{
  "a" = {
    "private" = "10.32.0.0/20"
    "public" = "10.32.240.0/24"
  }
  "b" = {
    "private" = "10.32.16.0/20"
    "public" = "10.32.241.0/24"
  }
  "c" = {
    "private" = "10.32.32.0/20"
    "public" = "10.32.242.0/24"
  }
}
{
  "private" = 4091
  "public" = 251
}
```

Now try to break it. Add the inherited VPCs' range to `plan.tf` as if it were a new VPC, plan, and put the file back:

```bash on:ctl
cd /root/cloud && cp plan.tf /tmp/plan.bak
sed -i 's|^  reserved .*|  reserved     = { datacenter = "10.0.0.0/12" }\n  extra        = { "vpc-x" = "10.0.0.0/16" }|' plan.tf
tofu plan -input=false -no-color
cp /tmp/plan.bak plan.tf
```

`sed -i` edits the file in place: `s|pattern|replacement|` finds the `reserved` line and writes it again with an `extra` line after it (`\n` is a new line). `tofu plan` works out what an apply would do, and changes nothing.

```text
Planning failed. OpenTofu encountered an error while generating this plan.


Error: Module output value precondition failed

  on modules/address-plan/outputs.tf line 6, in output "vpcs":
   6:     condition     = length(local.overlaps) == 0
    ├────────────────
    │ local.overlaps is tuple with 1 element
    ├────────────────
    │ Diff: 
    │     1 -> 0

The address plan overlaps: datacenter 10.0.0.0/12 overlaps vpc-x 10.0.0.0/16.
```

Then ask for six environments instead of three, which is allowed but leaves little room:

```bash on:ctl
cd /root/cloud && cp plan.tf /tmp/plan.bak
sed -i 's|^  environments .*|  environments = ["prod", "staging", "dev", "test", "perf", "sandbox"]|' plan.tf
tofu plan -input=false -no-color
cp /tmp/plan.bak plan.tf
```

```text
      + us-east-1-perf    = "10.36.0.0/16"
      + us-east-1-sandbox = "10.37.0.0/16"
      + us-east-1-test    = "10.35.0.0/16"
      + us-west-2-perf    = "10.44.0.0/16"
      + us-west-2-sandbox = "10.45.0.0/16"
      + us-west-2-test    = "10.43.0.0/16"
        # (6 unchanged attributes hidden)
    }
…
Warning: Check block assertion failed

  on modules/address-plan/main.tf line 27, in check "room_to_grow":
  27:     condition     = length(var.environments) <= 5
    ├────────────────
    │ var.environments is list of string with 6 elements

6 environments leave fewer than 3 spare /16s per region.
```

### What happened

The module created nothing (`Resources: 0 added`): it did arithmetic and saved outputs.

The overlap stopped the plan with an error naming both ranges: `10.0.0.0/16` lies inside the data center's `10.0.0.0/12`, so the inherited VPCs can never join the plan as they are.

Six environments planned fine and only warned. The third kind, the `validation` on `cloud_block`, refuses a wrong-sized block outright: `10.32.0.0/16` gives `Error: Invalid value for variable`.

The Predict: `us-west-2`'s dev VPC is `10.42.0.0/16`, so zone `c`'s private subnet is `cidrsubnet("10.42.0.0/16", 4, 2)`, `10.42.32.0/20`. A ninth environment fails the `environments` validation: a `/13` holds only eight `/16`s, and `cidrsubnet` could not number a ninth with 3 new bits anyway.

```quiz
question: "Why is the overlap test a precondition on the vpcs output and not a check block?"
choices:
  - text: "A failed precondition is an error that stops the plan, so an overlapping plan can never be applied; a failed check only warns"
    correct: true
    why: "Overlaps are the one mistake the plan must never let through. A check suits advice that should not stop anyone today, such as running out of spare /16s."
  - text: "Check blocks can't use cidrcontains"
    why: "A check's condition can use any function; the difference is what happens when it fails."
  - text: "A precondition runs only during apply"
    why: "It runs as early as it can: here, during the plan, since every range is known then."
```

## Part 2 — Tests that prove the plan refuses

**Why.** The precondition works today because you just watched it fail. Next year someone will "simplify" `main.tf`, and nobody will try `10.0.0.0/16` by hand again. A test does: it runs the module with known inputs and checks the answers, and it can insist that a bad input is still refused.

**Why this design.** Guardrail code fails silently when you only test the happy path: a refactoring mistake that accidentally empties the overlap list still passes every positive range check, while quietly disabling the safety net. Negative tests that explicitly expect a failure prove the guardrail is still alive.

Because the tests only run a plan, they create nothing, so teams can run them on every pull request before any change reaches production.

**How.** One test file, `/root/cloud/tests/address_plan.tftest.hcl`, with two runs:

| Run | Inputs | Passes when |
|---|---|---|
| `gives_the_planned_ranges` | the file's `variables`: Halden's plan | three `assert`s hold: prod's two `/16`s, zone b's two subnets, and 251 usable addresses in a `/24` |
| `refuses_an_overlap` | the same, plus `extra = { "vpc-x" = "10.0.0.0/16" }` | the precondition on `output.vpcs` fails, as `expect_failures` says it must |

Both runs use `command = plan`, so nothing is created, and a `module` block, so they test `./modules/address-plan` alone, not the whole folder with its VPCs.

```show
title: tofu test, one run at a time
text: Step through the test command's output for the two runs.
simplifies: The output is shown as tofu printed it; each step highlights the line that matters.
scene: {type: terminal, host: "root@ctl: /root/cloud", prompt: "#", from: "cloud-design-zones-address-plan, OpenTofu 1.13.12 (capture run)"}
simulate:
  - caption: "tofu test finds the file in tests/ and runs its runs in order. The first plans the module with Halden's inputs; its three asserts hold."
    run:
      cmd: tofu test -no-color
      out: |
        tests/address_plan.tftest.hcl... pass
          run "gives_the_planned_ranges"... pass
          run "refuses_an_overlap"... pass

        Success! 2 passed, 0 failed.
      hl: {'run "gives_the_planned_ranges"... pass': ok}
  - caption: "The second plans with vpc-x's 10.0.0.0/16 added. The precondition on output.vpcs fails, exactly as expect_failures says, so the run passes."
    run: {hl: {'run "refuses_an_overlap"... pass': ok}}
  - caption: "The summary counts runs. This is the line the lab's check reads."
    run: {hl: {"2 passed, 0 failed": ok}}
```

**Predict.** If you deleted the `expect_failures` line from the second run, what would `tofu test` report for it, and why is that the right answer?

**Task 2.** On `ctl`, write the test file and run `tofu test`.

```bash on:ctl
mkdir -p /root/cloud/tests
cat > /root/cloud/tests/address_plan.tftest.hcl <<'TF'
# Inputs for every run below; a run's own variables block changes only what it names
variables {
  cloud_block  = "10.32.0.0/12"
  regions      = ["us-east-1", "us-west-2"]
  environments = ["prod", "staging", "dev"]
  zones        = ["a", "b", "c"]
  reserved     = { datacenter = "10.0.0.0/12" }
}

run "gives_the_planned_ranges" {
  command = plan
  module {
    source = "./modules/address-plan"
  }
  assert {
    condition     = output.vpcs["us-east-1-prod"] == "10.32.0.0/16" && output.vpcs["us-west-2-prod"] == "10.40.0.0/16"
    error_message = "prod must be 10.32.0.0/16 in us-east-1 and 10.40.0.0/16 in us-west-2."
  }
  assert {
    condition     = output.subnets["us-east-1-prod"]["b"].private == "10.32.16.0/20" && output.subnets["us-east-1-prod"]["b"].public == "10.32.241.0/24"
    error_message = "zone b of prod must have 10.32.16.0/20 and 10.32.241.0/24."
  }
  assert {
    condition     = output.usable.public == 251
    error_message = "A /24 leaves 251 addresses after AWS's five."
  }
}

run "refuses_an_overlap" {
  command = plan
  module {
    source = "./modules/address-plan"
  }
  variables {
    extra = { "vpc-x" = "10.0.0.0/16" }
  }
  expect_failures = [output.vpcs]
}
TF
cd /root/cloud && tofu init -input=false -no-color && tofu test -no-color
```

| Piece | Means |
|---|---|
| `variables { … }` at the top | inputs for every run in the file, by the module's input names |
| `run "name" { … }` | one test: a plan or an apply, then its asserts. Runs go in file order |
| `command = plan` | plan only; the default is `apply`, which would create (and afterward destroy) whatever the module makes |
| `module { source = "./modules/address-plan" }` | test this module instead of the folder `tofu test` runs in; its inputs come from the `variables` blocks, not from the `module` block |
| `assert { condition, error_message }` | must be `true`, or the run fails with the message. `output.vpcs[...]` is the tested module's output; `==` compares, `&&` is "and" |
| `variables { extra = … }` inside a run | changes `extra` for that run only; the file's other inputs stay |
| `expect_failures = [output.vpcs]` | the conditions this run expects to fail: the run passes only if the precondition on `vpcs` fails |
| `tofu init` | needed again: OpenTofu has to load the module a test names |
| `tofu test -no-color` | finds `*.tftest.hcl` in the folder and in `tests`, runs every run, and prints a summary |

```text
tests/address_plan.tftest.hcl... pass
  run "gives_the_planned_ranges"... pass
  run "refuses_an_overlap"... pass

Success! 2 passed, 0 failed.
```

### What happened

Both runs planned the module alone and created nothing. The first proves the arithmetic: if someone changes a `cidrsubnet` in `main.tf`, an assert fails with its `error_message`.

The second proves the refusal: it passes *because* the plan failed, and only because it failed on the condition it names. If someone deleted the overlap test, the plan would succeed and that run would fail: OpenTofu reports a "Missing expected failure" when a listed condition doesn't fail, and any other error still counts against the run ([OpenTofu source, *run.go*](https://github.com/opentofu/opentofu/blob/main/internal/moduletest/run.go)).

The Predict: without `expect_failures`, the second run's plan fails on the precondition like any other plan, and `tofu test` reports that run as failed, with the same `The address plan overlaps` error you saw in Part 1.

That is right: the test no longer says the failure is expected, so a failing plan is a failing test. `expect_failures` turns "this must break" into something a test can pass.

```quiz
question: "The refuses_an_overlap run passed. What exactly did tofu test check?"
choices:
  - text: "That the plan failed, and that it failed on the precondition of output.vpcs, the condition named in expect_failures"
    correct: true
    why: "expect_failures names which condition must fail. A run that failed for another reason, or didn't fail at all, would not pass."
  - text: "That the plan created no resources"
    why: "With command = plan nothing is ever created; that is not what the run tests."
  - text: "That 10.0.0.0/16 is not in the outputs"
    why: "No assert looks at the outputs in that run: the precondition stops the plan before the outputs are saved."
```

## Part 3 — vpc-prod from the plan, over two zones

**Why.** A plan is only worth something if the VPCs take their ranges from it, not from someone's memory. `vpc-prod` is the first VPC Halden builds on the plan, and it should survive a zone going down, so it gets a subnet in each of two availability zones.

**How.** A new file, `/root/cloud/prod.tf`, that reads every range from `module.plan` and types none. Its security group lets in pings (the Internet Control Message Protocol, ICMP) and web traffic (the Transmission Control Protocol, TCP, port 80) from inside the VPC:

| Resource | Name in the API | Range or setting | Zone |
|---|---|---|---|
| `aws_vpc.prod` | `vpc-prod` | `module.plan.vpcs["us-east-1-prod"]`: `10.32.0.0/16` | (all of the region) |
| `aws_subnet.private["a"]`, `["b"]` | `a-private`, `b-private` | `10.32.0.0/20`, `10.32.16.0/20` | `us-east-1a`, `us-east-1b` |
| `aws_subnet.public["a"]`, `["b"]` | `a-public`, `b-public` | `10.32.240.0/24`, `10.32.241.0/24` | `us-east-1a`, `us-east-1b` |
| `aws_security_group.web` + three rules | `web` | in: ICMP and TCP port 80 from the VPC's range; out: everything | |
| `aws_network_interface.web["web1"]`, `["web2"]` | `web1`, `web2` | host 10 of the zone's private subnet: `10.32.0.10`, `10.32.16.10` | the subnet's |

The plan has room for zone `c`; `vpc-prod` uses two zones for now, and the third range stays free for the day it needs one. The public subnets stay empty in this lab: the next step puts a load balancer there.

```show
title: One VPC, two zones, one router
text: Step through what Task 3 creates and web1's first ping to web2 in the other zone.
simplifies: The public subnets, the security group's rules and the control network are left out; one ping is shown as one request and one reply.
stage:
  nodes:
    web1: {at: [60, 60], kind: host, label: "10.32.0.10"}
    za: {at: [260, 60], kind: switch, label: "zone us-east-1a"}
    vrouter: {at: [480, 170], kind: router, label: "VPC router"}
    zb: {at: [260, 280], kind: switch, label: "zone us-east-1b"}
    web2: {at: [60, 280], kind: host, label: "10.32.16.10"}
  links: [web1-za, {za-vrouter: a-private}, {vrouter-zb: b-private}, zb-web2]
tables:
  "vpc-prod's main route table":
    columns: [destination, target]
    rows: []
simulate:
  - caption: "aws_vpc creates vpc-prod with the plan's range. Its main route table gets one route by itself, the local route for the VPC's range."
    tables: {"vpc-prod's main route table": {set: [["10.32.0.0/16", "local"]]}}
  - caption: "Each zone gets a private subnet from the plan: a-private 10.32.0.0/20 in us-east-1a, b-private 10.32.16.0/20 in us-east-1b."
    ports: {vrouter:za: {text: 10.32.0.0/20, tone: info}, vrouter:zb: {text: 10.32.16.0/20, tone: info}}
  - caption: "The network interfaces get host 10 of their subnets. cloudsync sees them and puts the addresses on web1 and web2."
    ports: {web1:za: {text: .0.10, tone: ok}, web2:zb: {text: .16.10, tone: ok}}
  - caption: "web1 pings web2. The local route covers both subnets, so the VPC router sends it from zone a to zone b; web's rule allows ICMP from 10.32.0.0/16."
    send:
      - {path: [web1, za, vrouter, zb, web2], label: "echo request", color: "#1c7ed6"}
      - {path: [web2, zb, vrouter, za, web1], label: "echo reply", color: "#2b8a3e", at: 1.4}
```

**Predict.** `cloud-show vpcs` prints how many addresses each subnet has free. What number do you expect for `a-private` once `web1`'s interface is in it, and for `a-public`, which is empty?

**Task 3.** On `ctl`, write `/root/cloud/prod.tf` and apply it.

```bash on:ctl
cat > /root/cloud/prod.tf <<'TF'
locals {
  prod  = module.plan.subnets["us-east-1-prod"]
  zones = { a = "us-east-1a", b = "us-east-1b" }
  vms   = { web1 = "a", web2 = "b" }
}

resource "aws_vpc" "prod" {
  cidr_block = module.plan.vpcs["us-east-1-prod"]
  tags       = { Name = "vpc-prod" }
}

resource "aws_subnet" "private" {
  for_each          = local.zones
  vpc_id            = aws_vpc.prod.id
  cidr_block        = local.prod[each.key].private
  availability_zone = each.value
  tags              = { Name = "${each.key}-private" }
}

resource "aws_subnet" "public" {
  for_each          = local.zones
  vpc_id            = aws_vpc.prod.id
  cidr_block        = local.prod[each.key].public
  availability_zone = each.value
  tags              = { Name = "${each.key}-public" }
}

resource "aws_security_group" "web" {
  name   = "web"
  vpc_id = aws_vpc.prod.id
}

resource "aws_security_group_rule" "web_in" {
  for_each          = { icmp = [-1, -1], tcp = [80, 80] }
  security_group_id = aws_security_group.web.id
  type              = "ingress"
  protocol          = each.key
  from_port         = each.value[0]
  to_port           = each.value[1]
  cidr_blocks       = [aws_vpc.prod.cidr_block]
}

resource "aws_security_group_rule" "web_out" {
  security_group_id = aws_security_group.web.id
  type              = "egress"
  protocol          = "-1"
  from_port         = 0
  to_port           = 0
  cidr_blocks       = ["0.0.0.0/0"]
}

# host number 10 of each VM's zone subnet: 10.32.0.10 and 10.32.16.10
resource "aws_network_interface" "web" {
  for_each        = local.vms
  subnet_id       = aws_subnet.private[each.value].id
  private_ips     = [cidrhost(local.prod[each.value].private, 10)]
  security_groups = [aws_security_group.web.id]
  tags            = { Name = each.key, "pyite:node" = each.key }
}
TF
cd /root/cloud && tofu apply -auto-approve -input=false -no-color
```

| Argument | Means |
|---|---|
| `cidr_block` (on `aws_vpc`) | the VPC's first range, from the plan; it can never be removed or resized later |
| `tags = { Name = … }` | AWS's labels; `Name` is the one the console and `cloud-show` print |
| `for_each = local.zones` | one subnet per entry of the map: `each.key` is the zone letter, `each.value` the zone's name |
| `vpc_id = aws_vpc.prod.id` | the subnet's VPC, by the ID the VPC got when it was created; the reference also makes OpenTofu create the VPC first |
| `cidr_block` (on `aws_subnet`) | the subnet's range: `local.prod["a"].private` is the plan's private `/20` for zone a |
| `availability_zone` | the one zone the subnet lives in |
| `name`, `vpc_id` (on `aws_security_group`) | the group's name and the VPC it belongs to; the rules are separate resources, below |
| `type`, `protocol`, `from_port`, `to_port`, `cidr_blocks` (on a rule) | `ingress` (in) or `egress` (out); `icmp`, `tcp` or `-1` (every protocol); the port range (ICMP has no ports, so `-1`; with `-1` as the protocol, `0` to `0` means all); and the sources or destinations allowed |
| `subnet_id`, `private_ips`, `security_groups` (on `aws_network_interface`) | the interface's subnet, its address (`cidrhost(<the /20>, 10)`), and the groups that filter it |
| `"pyite:node" = each.key` | this lab's tag: it tells cloudsync which lab node gets the interface's address. AWS has no such tag |

Look at the VPC in the API, then at `web1`:

```bash on:ctl
cloud-show vpcs | sed -n '/^vpc-prod /,/^vpc-x /p'
cd /root/cloud && tofu state list
```

`sed -n '/a/,/b/p'` prints only the lines from one matching `a` to the next matching `b`: `vpc-prod`'s block. `tofu state list` lists every resource OpenTofu now manages here.

```bash on:web1
ip -br addr show eth1
ip route
ping -c 3 -W 1 10.32.16.10
```

`ip -br` prints one short line per interface; `ping -c 3 -W 1` sends three echo requests and waits at most one second for each reply.

```show
title: Zone a to zone b, live
text: After Task 3, real packets on web2's link in zone b while you run the test web1 reaches web2 across the zones. Each echo request comes from 10.32.0.10 in the other zone, and web2 answers it.
live: {link: "zb:eth2", filter: icmp, after: 3}
```

```text
vpc-prod vpc-554f3ef11fd30ddb2: 10.32.0.0/16
  subnet a-private 10.32.0.0/20 in us-east-1a, 4090 addresses free
    interface web1 10.32.0.10
  subnet b-private 10.32.16.0/20 in us-east-1b, 4090 addresses free
    interface web2 10.32.16.10
  subnet a-public 10.32.240.0/24 in us-east-1a, 251 addresses free
  subnet b-public 10.32.241.0/24 in us-east-1b, 251 addresses free
vpc-x vpc-71e5c53f22aeab8b0: 10.0.0.0/16
aws_network_interface.legacy["x"]
…
aws_network_interface.web["web1"]
aws_network_interface.web["web2"]
…
aws_security_group.web
aws_security_group_rule.web_in["icmp"]
aws_security_group_rule.web_in["tcp"]
aws_security_group_rule.web_out
…
aws_subnet.private["a"]
aws_subnet.private["b"]
aws_subnet.public["a"]
aws_subnet.public["b"]
…
aws_vpc.prod
eth1@if2302      UP             10.32.0.10/20 fe80::a8c1:abff:fe54:d01d/64 
default via 10.32.0.1 dev eth1 
10.32.0.0/20 dev eth1 proto kernel scope link src 10.32.0.10 
10.250.0.0/24 dev eth9 proto kernel scope link src 10.250.0.31 
172.20.20.0/24 dev eth0 proto kernel scope link src 172.20.20.43 
64 bytes from 10.32.16.10: icmp_seq=1 ttl=63 time=0.496 ms
64 bytes from 10.32.16.10: icmp_seq=2 ttl=63 time=0.090 ms
64 bytes from 10.32.16.10: icmp_seq=3 ttl=63 time=0.132 ms
3 packets transmitted, 3 received, 0% packet loss, time 2027ms
```

In **Tests**, **web1 reaches web2 across the zones** does the same from the panel, and **What cloudsync did on the VPC router** shows the commands `vrouter` got from the API:

```bash on:vrouter
tail -n 25 /var/log/cloudsync.log
```

```text
2026-12-24 22:08:40 generation 1: 10 items
2026-12-24 22:08:40 apply router base  (the VPC router)
2026-12-24 22:08:40 apply local route 10.32.0.0/16  (vpc-554f3ef11fd30ddb2 local route 10.32.0.0/16)
2026-12-24 22:08:40 apply port eth1 gateway 10.32.0.1  (subnet-004e0a8090b15bd1c on web1's port)
2026-12-24 22:08:40 apply host route 10.32.0.10  (eni-1ee8fcc4560aecf6a 10.32.0.10)
2026-12-24 22:08:40 apply port eth2 gateway 10.32.16.1  (subnet-da10f285b5a894570 on web2's port)
2026-12-24 22:08:40 apply host route 10.32.16.10  (eni-06f51cb2288d0ff2f 10.32.16.10)
2026-12-24 22:08:40 apply table 102 rt-main  (rtb-57d6b69085117853f (rt-main))
2026-12-24 22:08:40 apply rule iif eth1  (subnet-004e0a8090b15bd1c (web1) -> rtb-57d6b69085117853f (rt-main), no explicit association: the main route table)
2026-12-24 22:08:40 apply rule iif eth2  (subnet-da10f285b5a894570 (web2) -> rtb-57d6b69085117853f (rt-main), no explicit association: the main route table)
2026-12-24 22:08:40 apply nft table inet vpc  (source/destination check, security groups, peering guard)
```

### What happened

Every range came from the plan, and the API agrees with it. The Predict: `a-private` has 4,090 addresses free, the module's 4,091 less `web1`'s one interface; the empty `a-public` has 251, AWS's `/24` less its five.

<details class="deeper"><summary>Going deeper: what cloudsync built</summary>

`web1`'s gateway is `10.32.0.1`, the base of its subnet plus one, the address AWS keeps "for the VPC router". The ping crossed from zone a to zone b with a time to live (TTL) of 63: one router on the way, `vrouter`.

cloudsync's log is the API turned into Linux: the VPC's local route, one gateway port per subnet, a host route per network interface, and a rule that sends both subnets to the main route table `rt-main`, because neither subnet has a table of its own.

The full `cloud-show vpcs` also lists a VPC with no name, `172.31.0.0/16`, with a `/20` in each of six zones: the API's default VPC. Its range is in no use at Halden, but a reason to keep `172.31.0.0/16` out of any plan.

</details>

```quiz
question: "Could vpc-prod have one subnet, 10.32.0.0/19, covering both zones, to save a range?"
choices:
  - text: "No: an AWS subnet lives in exactly one availability zone, so two zones need at least two subnets"
    correct: true
    why: "AWS: each subnet must reside entirely within one Availability Zone and cannot span zones. That is why the plan gives every zone its own ranges."
  - text: "Yes, if the subnet is a /16"
    why: "Size has nothing to do with it; a subnet of any size is in one zone."
  - text: "Yes, but only for public subnets"
    why: "Public or private, a subnet is in one zone."
```

## Part 4 — Ranges given out by hand

**Why.** The two inherited VPCs keep `10.0.0.0/16` for now: renumbering a shop means a change window for every application and partner that knows its addresses. That range can't join the plan (Part 1). To join anything later in this series, each shop needs a second, *routable* range that nothing else uses, and the plan must record it, or the next new VPC will be given it again.

**Why this design.** Pulling hand-allocated exceptions from the *top* of the region's spare pool (10.39.0.0/16) rather than the next sequential slot (10.35.0.0/16) keeps the lower spare blocks contiguous for future environments that follow the standard pattern.

Recording those exceptions inside the same overlap check ensures that if the company eventually adds an eighth environment, the plan refuses the collision before anyone applies it.

**How.** Ranges that don't follow the region and environment pattern go in the module's `extra` input. The precondition checks them against every VPC, every other extra range and the data center, like the rest. Where they come from: `us-east-1`'s `/13` still has five spare `/16`s, `10.35.0.0/16` to `10.39.0.0/16`. The last one, `10.39.0.0/16`, becomes the pool for hand-given ranges, and each shop gets a `/24` of it:

| Name | Range | Why that one |
|---|---|---|
| `vpc-x-routable` | `10.39.1.0/24` | in us-east-1's last spare `/16`, which no environment will take before the eighth |
| `vpc-y-routable` | `10.39.2.0/24` | the next `/24`; `10.39.0.0/24` is left free |

```show
title: Two routable ranges, checked like the rest
text: "Step through Task 4: what the plan refuses, and what it takes."
simplifies: Only us-east-1's VPCs are listed; us-west-2's three and the subnets are left out.
scene:
  type: table
  from: "cloud-design-zones-address-plan, OpenTofu 1.13.12 (capture run)"
tables:
  "address_plan (us-east-1)":
    columns: [name, range, checked against]
    rows:
      - ["datacenter (reserved)", "10.0.0.0/12", "every range"]
      - ["us-east-1-prod", "10.32.0.0/16", "every range"]
      - ["us-east-1-staging", "10.33.0.0/16", "every range"]
      - ["us-east-1-dev", "10.34.0.0/16", "every range"]
simulate:
  - caption: "The inherited VPCs' own range, 10.0.0.0/16, would overlap the data center's 10.0.0.0/12, and each other: the precondition refuses it."
    tables: {"address_plan (us-east-1)": {set: [["vpc-x (refused)", "10.0.0.0/16", "overlaps datacenter"]]}}
    mark: {"address_plan (us-east-1)": {"vpc-x (refused)": bad}}
  - caption: "Instead, each shop gets a /24 from 10.39.0.0/16, us-east-1's last spare /16."
    tables:
      "address_plan (us-east-1)":
        del: ["vpc-x (refused)"]
        set: [["vpc-x-routable", "10.39.1.0/24", "every range"], ["vpc-y-routable", "10.39.2.0/24", "every range"]]
    mark: {"address_plan (us-east-1)": {"vpc-x-routable": ok, "vpc-y-routable": ok}}
  - caption: "A hand-given range inside a planned VPC, 10.32.1.0/24 in prod, would be caught the same way."
    mark: {"address_plan (us-east-1)": {"us-east-1-prod": warn}}
```

**Predict.** After Task 4, someone gives `vpc-y-routable` the range `10.39.1.128/25` by mistake. Which two names will the error message list?

**Task 4.** On `ctl`, write `plan.tf` again with the `extra` input and apply it.

```bash on:ctl
cat > /root/cloud/plan.tf <<'TF'
# Halden Outfitters' address plan: 10.32.0.0/12 for the cloud, the data center keeps 10.0.0.0/12
module "plan" {
  source       = "./modules/address-plan"
  cloud_block  = "10.32.0.0/12"
  regions      = ["us-east-1", "us-west-2"]
  environments = ["prod", "staging", "dev"]
  zones        = ["a", "b", "c"]
  reserved     = { datacenter = "10.0.0.0/12" }
  # given out by hand: the routable ranges of the two inherited VPCs, from us-east-1's last spare /16
  extra = { "vpc-x-routable" = "10.39.1.0/24", "vpc-y-routable" = "10.39.2.0/24" }
}

output "address_plan" {
  value = module.plan.vpcs
}
TF
cd /root/cloud && tofu apply -auto-approve -input=false -no-color
tofu output address_plan
```

`extra` is a map from a name to a range; the names become keys of `address_plan` next to the VPCs'. No resource uses these ranges yet, so nothing in the cloud changes.

```text
{
  "us-east-1-dev" = "10.34.0.0/16"
  "us-east-1-prod" = "10.32.0.0/16"
  "us-east-1-staging" = "10.33.0.0/16"
  "us-west-2-dev" = "10.42.0.0/16"
  "us-west-2-prod" = "10.40.0.0/16"
  "us-west-2-staging" = "10.41.0.0/16"
  "vpc-x-routable" = "10.39.1.0/24"
  "vpc-y-routable" = "10.39.2.0/24"
}
```

Try the Predict, and put the file back:

```bash on:ctl
cd /root/cloud && cp plan.tf /tmp/plan.bak
sed -i 's|10.39.2.0/24|10.39.1.128/25|' plan.tf
tofu plan -input=false -no-color
cp /tmp/plan.bak plan.tf
```

```text
Planning failed. OpenTofu encountered an error while generating this plan.


Error: Module output value precondition failed

  on modules/address-plan/outputs.tf line 6, in output "vpcs":
   6:     condition     = length(local.overlaps) == 0
    ├────────────────
    │ local.overlaps is tuple with 1 element
    ├────────────────
    │ Diff: 
    │     1 -> 0

The address plan overlaps: vpc-x-routable 10.39.1.0/24 overlaps
vpc-y-routable 10.39.1.128/25.
```

### What happened

`address_plan` now lists the two routable ranges next to the six VPCs, and every later step of the series reads them from here: `cloud-design-zones-overlapping-ranges` gives each shop's VPC its routable range and a private Network Address Translation (NAT) gateway in it.

The Predict: the error names `vpc-x-routable 10.39.1.0/24` and `vpc-y-routable 10.39.1.128/25`, because the `/25` is the upper half of the `/24`.

The same check catches a hand-given range inside a planned VPC: in the capture, `10.32.1.0/24` gave `us-east-1-prod 10.32.0.0/16 overlaps vpc-x-routable 10.32.1.0/24`.

```quiz
question: "Why are the inherited VPCs' routable ranges in the plan at all, when no resource uses them in this lab?"
choices:
  - text: "So that nothing else is ever given them: the precondition checks every new VPC and extra range against them"
    correct: true
    why: "An address plan is a list of what is taken. A range in use that isn't on the list is the next overlap."
  - text: "tofu apply creates the ranges in AWS"
    why: "The module creates nothing; the ranges exist only in its outputs until a later step associates them with the VPCs."
  - text: "They replace 10.0.0.0/16 in vpc-x and vpc-y"
    why: "The VPCs keep 10.0.0.0/16. The routable ranges are added next to it, in a later step of the series."
```

## The real cloud against what we built

| | AWS | Azure | Google Cloud | This lab |
|---|---|---|---|---|
| the network and its scope | a VPC, in one region | a virtual network, "limited to a single region", but it "does span availability zones" | a VPC network is global; "Subnets are regional resources" | `vpc-prod` in `us-east-1` (moto) |
| a subnet and the zones | in one Availability Zone; it "cannot span zones" | (the virtual network spans the region's zones) | regional: a VM in any zone of the region can use it | one per zone: `a-private`, `b-private` |
| recommended ranges | RFC 1918 | RFC 1918, and RFC 6598's `100.64.0.0/10` | RFC 1918 and other private ranges; avoid `10.128.0.0/9`, auto mode's | `10.32.0.0/12` |
| subnet sizes | `/16` to `/28` | `/29` smallest | `/29` smallest (eight addresses); Google recommends at most `/8` | `/20` and `/24` |
| addresses kept per subnet | 5: network, router, DNS, future use, broadcast | 5: network, default gateway, two for DNS, broadcast | 4: network, default gateway, second-to-last, broadcast | AWS's 5 (`usable`: 4,091 and 251) |
| changing a range later | a VPC can add ranges; an existing range can't grow or shrink, and the first can't be removed | a virtual network's ranges can be added, removed and modified; a subnet only while nothing is deployed in it | a subnet's primary range can be expanded, never shrunk | not tried |
| overlap | no peering between overlapping ranges | no peering "if address spaces overlap" | no overlapping subnet ranges in one network or between peered networks | refused by the module's precondition |
| a managed address plan | VPC IP Address Manager (IPAM): pools that "plan, track, and monitor" addresses and allocate ranges to VPCs | Virtual Network Manager IP address management: pools that "assign nonoverlapping CIDRs" | (none named here) | the `address-plan` module and `tofu test` |

## Summary

- A VPC's first range can never be resized or removed, and overlapping ranges can't be peered, so the plan comes before the
  first VPC.
- Each extra bit of prefix length halves a range. The plan gives every level a fixed share: a block for the cloud, one per
  region, one per environment, then private and public subnets per zone.
- AWS keeps five addresses in every subnet, and a subnet lives in one availability zone, so two zones need at least two
  subnets.
- You wrote the plan as an OpenTofu module that creates nothing: it works out ranges and hands them back as outputs.
- A failed validation or precondition is an error that stops the plan; a failed check block only warns. The overlap test is a
  precondition because an overlapping plan must never be applied.
- You proved both sides with tests: one run checks the arithmetic, and one passes only because the module refuses a bad
  range.
- You built the production VPC from the module's outputs, over two zones, and sent traffic from one zone to the other.
- Ranges given out by hand go into the same plan, so the same check protects them from every later range.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| CIDR notation | an address and a prefix length that together name a range | Concepts for this lab |
| Address plan | the ranges for every region, environment and zone, cut from one block | Concepts for this lab |
| Reserved addresses | the five addresses AWS keeps in every subnet | Concepts for this lab |
| Module | a folder of OpenTofu files that another configuration calls with inputs, and that hands back outputs | Concepts for this lab |
| Validation | a condition on an input variable; when it fails, the value is refused | Concepts for this lab |
| Precondition | a condition on an output or a resource; when it fails, the plan stops with an error | Concepts for this lab |
| Check block | a condition that only warns when it fails | Concepts for this lab |
| Run block | one test: a plan or an apply, followed by its asserts | Part 2 |
| Expected failure | a condition a test run lists because it must fail for the run to pass | Part 2 |
| Hand-given range | a range outside the region and environment pattern, recorded in the plan so nothing else gets it | Part 4 |

## Verify

```console
labctl check cloud-design-zones-address-plan
```

## Security lens

- **An overlap is a security problem, not only a routing one.** When two networks share a range, a route meant for one sends traffic to the other. Refusing overlaps in code, before the apply, keeps that from ever reaching a route table.
- **Ranges are the raw material of every rule.** Security groups, network access control lists (ACLs) and firewalls name ranges. A plan where each region and environment has its own block lets one rule say "all of prod" or "all of us-west-2" (`10.32.0.0/16`, `10.40.0.0/13`), and a rule that says `10.0.0.0/8` is easy to spot as too wide.
- **Keep the plan in one place, and review changes to it.** Every VPC here reads its range from `module.plan`, so a change to the plan is one reviewed, tested change to one file.
- **Record what you don't own, too.** The data center's block is in `reserved`, and the shops' routable ranges in `extra`. A range in use that isn't in the plan is the one the next team will be handed.

## Further consideration

1. The plan gives each environment a `/16` in every region, even if dev never runs in `us-west-2`. What does that cost, and what would you gain by a plan that hands out ranges only where a VPC exists, as AWS's IPAM does with pools?
2. `us-east-1` has five spare `/16`s, and one of them now holds hand-given ranges. What would you do when a ninth environment arrives, given that the module refuses more than eight and AWS's largest VPC range is a `/16`?
3. The overlap test compares every pair of ranges, so it grows with the square of their number. At what point would you split the plan, and how would two plans make sure they don't overlap each other?
4. The plan uses zone letters, which AWS maps to different physical zones in different accounts. If prod and staging lived in two accounts and had to fail over together, which zone names would you put in the plan, and where do you find them?

## Reference

- [AWS, *VPC peering basics*](https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-basics.html): no peering between VPCs with matching or overlapping CIDR blocks (Concepts)
- [AWS, *VPC CIDR blocks*](https://docs.aws.amazon.com/vpc/latest/userguide/vpc-cidr-blocks.html): allowed VPC sizes `/16` to `/28`, the RFC 1918 recommendation, secondary ranges, no resizing and no removing the first range, no overlap for peering (Concepts, comparison)
- [AWS, *Subnet CIDR blocks*](https://docs.aws.amazon.com/vpc/latest/userguide/subnet-sizing.html): subnet sizes `/16` to `/28`, the five reserved addresses, no broadcast in a VPC (Concepts, Part 1, comparison)
- [AWS, *Subnets for your VPC*](https://docs.aws.amazon.com/vpc/latest/userguide/configure-subnets.html): a subnet resides in one Availability Zone (Concepts, Part 3, comparison)
- [AWS, *Availability Zone IDs for your AWS resources*](https://docs.aws.amazon.com/ram/latest/userguide/working-with-az-ids.html): zone names mapped per account, zone IDs the same everywhere (Concepts, Further consideration)
- [AWS, *What is IPAM?*](https://docs.aws.amazon.com/vpc/latest/ipam/what-it-is-ipam.html): plan, track and monitor addresses; allocate ranges to VPCs (Introduction, comparison, Further consideration)
- [Microsoft Learn, *Azure Virtual Network FAQ*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-networks-faq): recommended ranges, five reserved addresses, `/29` smallest subnet, regional virtual networks spanning zones, changing ranges, no peering with overlap (comparison)
- [Microsoft Learn, *IP address management in Azure Virtual Network Manager*](https://learn.microsoft.com/en-us/azure/virtual-network-manager/concept-ip-address-management): pools that assign nonoverlapping ranges (Introduction, comparison)
- [Google Cloud, *Subnets*](https://docs.cloud.google.com/vpc/docs/subnets): regional subnets, valid ranges, four unusable addresses, sizes, no overlapping ranges in a network or between peered networks (comparison)
- [Google Cloud, *VPC networks*](https://docs.cloud.google.com/vpc/docs/vpc): global networks, auto mode's `10.128.0.0/9`, custom mode for production, VMs in any zone of a subnet's region (comparison)
- [Google Cloud, *Create and manage VPC networks*](https://docs.cloud.google.com/vpc/docs/create-modify-vpc-networks): expanding a subnet's primary range, never shrinking it (comparison)
- [OpenTofu, *cidrsubnet*](https://opentofu.org/docs/language/functions/cidrsubnet/), [*cidrhost*](https://opentofu.org/docs/language/functions/cidrhost/), [*cidrcontains*](https://opentofu.org/docs/language/functions/cidrcontains/): the three range functions (Concepts, Part 1)
- [OpenTofu, *Custom conditions*](https://opentofu.org/docs/language/expressions/custom-conditions/): variable validation and output preconditions (Concepts, Part 1)
- [OpenTofu, *Checks*](https://opentofu.org/docs/language/checks/): check blocks warn and run last (Concepts, Part 1)
- [OpenTofu, *Function calls*](https://opentofu.org/docs/language/expressions/function-calls/): expanding a list into arguments with `...` (Part 1)
- [OpenTofu, *Command: test*](https://opentofu.org/docs/cli/commands/test/): test files and folders, `run`, `command`, the `module` block, `variables` precedence, `assert`, `expect_failures`, `-test-directory` (Concepts, Part 2)
- [OpenTofu source, *run.go*](https://github.com/opentofu/opentofu/blob/main/internal/moduletest/run.go): how a test run treats expected and unexpected failures (Part 2)
- [RFC 1918, *Address Allocation for Private Internets*](https://www.rfc-editor.org/rfc/rfc1918.html): the private ranges (Concepts)
- [RFC 4632, *Classless Inter-domain Routing (CIDR)*](https://www.rfc-editor.org/rfc/rfc4632.html): prefix notation, classful limits, the Routing and Addressing group (§2, Introduction), and hierarchical route aggregation (Concepts)
- [RFC 1519, *Classless Inter-Domain Routing (CIDR): an Address Assignment and Aggregation Strategy*](https://www.rfc-editor.org/rfc/rfc1519.html), September 1993: the original CIDR specification and its authors (Introduction)
- [Steve Roberts, *Network Address Management and Auditing at Scale with Amazon VPC IP Address Manager*](https://aws.amazon.com/blogs/aws/network-address-management-and-auditing-at-scale-with-amazon-vpc-ip-address-manager/), AWS News Blog, December 1, 2021: why IPAM was built (Introduction)
- [OpenTofu, *OpenTofu is going GA*](https://opentofu.org/blog/opentofu-is-going-ga/), January 10, 2024, and [*The OpenTofu fork is now available!*](https://opentofu.org/blog/the-opentofu-fork-is-now-available/), September 5, 2023: the testing feature in 1.6.0, the fork from Terraform (Introduction)
