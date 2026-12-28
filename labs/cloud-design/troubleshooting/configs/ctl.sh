#!/bin/bash
# ctl: your controller. OpenTofu with the AWS provider (hashicorp/aws, from pyite/auto's offline mirror), pointed at
# the cloud's API on api (moto). This script gives ctl its address and Halden Outfitters' cloud code as it is today:
# /root/cloud, the network the series cloud-design-zones built (the address plan module and its tests, vpc-prod over
# two zones with the load balancer, IPv6 and the network ACL, the two inherited VPCs, their private NAT gateways and
# the transit gateway) with the changes made since, applied once; then what happened in the console afterwards; and
# the analytics team's new code in /root/analytics.
ip addr replace 10.250.0.10/24 dev eth1
ip link set eth1 mtu 1500 up
ip -6 route del default dev eth0 2>/dev/null

mkdir -p /root/cloud/modules/address-plan /root/cloud/tests /root/analytics
cat > /root/cloud/providers.tf <<'TF'
# The AWS provider, talking to the lab's own API (moto on api, port 5000) instead of AWS. The keys are
# placeholders moto accepts; the skip_ settings stop the provider from asking AWS who you are.
terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "6.75.0"
    }
  }
}

provider "aws" {
  region                      = "us-east-1"
  access_key                  = "pyite"
  secret_key                  = "pyite"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true
  skip_region_validation      = true
  max_retries                 = 1
  endpoints {
    ec2   = "http://api:5000"
    elbv2 = "http://api:5000"
    sts   = "http://api:5000"
  }
}
TF
cat > /root/cloud/legacy.tf <<'TF'
# Two VPCs that came with the two web shops Halden Outfitters bought last year. Both teams picked 10.0.0.0/16, the
# first range in the console's examples, and both put their order service at 10.0.1.10. They work on their own;
# they can't be joined to anything that also uses 10.0.0.0/16.
locals {
  legacy = { x = "vpc-x", y = "vpc-y" }
}

resource "aws_vpc" "legacy" {
  for_each   = local.legacy
  cidr_block = "10.0.0.0/16"
  tags       = { Name = each.value }
}

resource "aws_subnet" "legacy" {
  for_each          = local.legacy
  vpc_id            = aws_vpc.legacy[each.key].id
  cidr_block        = "10.0.1.0/24"
  availability_zone = "us-east-1a"
  tags              = { Name = "${each.value}-app" }
}

resource "aws_security_group" "legacy" {
  for_each = local.legacy
  name     = "${each.value}-app"
  vpc_id   = aws_vpc.legacy[each.key].id
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_network_interface" "legacy" {
  for_each        = local.legacy
  subnet_id       = aws_subnet.legacy[each.key].id
  private_ips     = ["10.0.1.10"]
  security_groups = [aws_security_group.legacy[each.key].id]
  tags            = { Name = "vm${each.key}", "pyite:node" = "vm${each.key}" }
}
TF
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
  # given out by hand: the routable ranges of the two inherited VPCs, from us-east-1's last spare /16
  extra = { "vpc-x-routable" = "10.39.1.0/24", "vpc-y-routable" = "10.39.2.0/24" }
}

output "address_plan" {
  value = module.plan.vpcs
}
TF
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
cat > /root/cloud/prod.tf <<'TF'
locals {
  prod  = module.plan.subnets["us-east-1-prod"]
  zones = { a = "us-east-1a", b = "us-east-1b" }
  vms   = { web1 = "a", web2 = "b" }
  # each zone's /64 numbers inside the VPC's /56: private 0 and 1, public 240 and 241
  zone6 = { a = 0, b = 1 }
}

resource "aws_vpc" "prod" {
  cidr_block                       = module.plan.vpcs["us-east-1-prod"]
  assign_generated_ipv6_cidr_block = true
  tags                             = { Name = "vpc-prod" }
}

resource "aws_subnet" "private" {
  for_each          = local.zones
  vpc_id            = aws_vpc.prod.id
  cidr_block        = local.prod[each.key].private
  ipv6_cidr_block   = cidrsubnet(aws_vpc.prod.ipv6_cidr_block, 8, local.zone6[each.key])
  availability_zone = each.value
  tags              = { Name = "${each.key}-private" }
}

resource "aws_subnet" "public" {
  for_each          = local.zones
  vpc_id            = aws_vpc.prod.id
  cidr_block        = local.prod[each.key].public
  ipv6_cidr_block   = cidrsubnet(aws_vpc.prod.ipv6_cidr_block, 8, 240 + local.zone6[each.key])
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

# IPv6 rules are rules of their own: an IPv4 range never matches an IPv6 packet
resource "aws_security_group_rule" "web_in6" {
  security_group_id = aws_security_group.web.id
  type              = "ingress"
  protocol          = "icmpv6"
  from_port         = -1
  to_port           = -1
  ipv6_cidr_blocks  = [aws_vpc.prod.ipv6_cidr_block]
}

resource "aws_security_group_rule" "web_out6" {
  security_group_id = aws_security_group.web.id
  type              = "egress"
  protocol          = "-1"
  from_port         = 0
  to_port           = 0
  ipv6_cidr_blocks  = ["::/0"]
}

# host number 10 of each VM's zone subnet: 10.32.0.10 and 10.32.16.10, 2400:6500:1::a and 2400:6500:1:1::a
resource "aws_network_interface" "web" {
  for_each        = local.vms
  subnet_id       = aws_subnet.private[each.value].id
  private_ips     = [cidrhost(local.prod[each.value].private, 10)]
  ipv6_addresses  = [cidrhost(aws_subnet.private[each.value].ipv6_cidr_block, 10)]
  security_groups = [aws_security_group.web.id]
  tags            = { Name = each.key, "pyite:node" = each.key }
}
TF
cat > /root/cloud/edge.tf <<'TF'
resource "aws_internet_gateway" "prod" {
  vpc_id = aws_vpc.prod.id
  tags   = { Name = "igw-prod" }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.prod.id
  tags   = { Name = "rt-public" }
}

resource "aws_route" "public_default" {
  route_table_id         = aws_route_table.public.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.prod.id
}

resource "aws_route_table_association" "public" {
  for_each       = aws_subnet.public
  subnet_id      = each.value.id
  route_table_id = aws_route_table.public.id
}
TF
cat > /root/cloud/lb.tf <<'TF'
resource "aws_security_group" "lb" {
  name   = "lb"
  vpc_id = aws_vpc.prod.id
}

resource "aws_security_group_rule" "lb_in" {
  security_group_id = aws_security_group.lb.id
  type              = "ingress"
  protocol          = "tcp"
  from_port         = 80
  to_port           = 80
  cidr_blocks       = ["0.0.0.0/0"]
}

resource "aws_security_group_rule" "lb_out" {
  security_group_id = aws_security_group.lb.id
  type              = "egress"
  protocol          = "tcp"
  from_port         = 80
  to_port           = 80
  cidr_blocks       = [aws_vpc.prod.cidr_block]
}

resource "aws_security_group_rule" "web_from_lb" {
  security_group_id        = aws_security_group.web.id
  type                     = "ingress"
  protocol                 = "tcp"
  from_port                = 80
  to_port                  = 80
  source_security_group_id = aws_security_group.lb.id
}

resource "aws_lb" "web" {
  name               = "lb-web"
  load_balancer_type = "application"
  internal           = false
  subnets            = [for s in aws_subnet.public : s.id]
  security_groups    = [aws_security_group.lb.id]
}

resource "aws_lb_target_group" "web" {
  name        = "tg-web"
  port        = 80
  protocol    = "HTTP"
  target_type = "ip"
  vpc_id      = aws_vpc.prod.id
  health_check {
    path                = "/"
    interval            = 5
    timeout             = 2
    healthy_threshold   = 2
    unhealthy_threshold = 2
    matcher             = "200"
  }
}

resource "aws_lb_target_group_attachment" "web" {
  for_each         = aws_network_interface.web
  target_group_arn = aws_lb_target_group.web.arn
  target_id        = each.value.private_ip
  port             = 80
}

resource "aws_lb_listener" "web" {
  load_balancer_arn = aws_lb.web.arn
  port              = 80
  protocol          = "HTTP"
  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.web.arn
  }
}
TF
cat > /root/cloud/ipv6-edge.tf <<'TF'
resource "aws_egress_only_internet_gateway" "prod" {
  vpc_id = aws_vpc.prod.id
  tags   = { Name = "eigw-prod" }
}

# The IPv6 default route of both route tables in one resource: the main route table (a-private, b-private) and
# rt-public (a-public, b-public). Two resources that did the same thing were tidied into one (Dec 21).
locals {
  ipv6_default = {
    main   = aws_vpc.prod.main_route_table_id
    public = aws_route_table.public.id
  }
}

resource "aws_route" "default6" {
  for_each                    = local.ipv6_default
  route_table_id              = each.value
  destination_ipv6_cidr_block = "::/0"
  gateway_id                  = aws_internet_gateway.prod.id
}
TF
cat > /root/cloud/nacl.tf <<'TF'
resource "aws_network_acl" "private" {
  vpc_id     = aws_vpc.prod.id
  subnet_ids = [for s in aws_subnet.private : s.id]
  tags       = { Name = "acl-private" }
}

locals {
  prod_v6 = aws_vpc.prod.ipv6_cidr_block
  # inbound (egress = false) and outbound rules; "-1" is every protocol. 10.32.0.0/12 is the address plan's cloud
  # block: vpc-prod with the load balancer, and the inherited VPCs' routable ranges 10.39.1.0/24 and 10.39.2.0/24.
  # "58" is ICMPv6, and icmp its type: 2 is Packet Too Big, which IPv6 Path MTU Discovery needs (RFC 4890 4.3.1)
  acl_private = {
    in-100  = { rule = 100, egress = false, protocol = "-1", from = 0, to = 0, v4 = "10.32.0.0/12", v6 = null, icmp = null }
    in-105  = { rule = 105, egress = false, protocol = "-1", from = 0, to = 0, v4 = null, v6 = local.prod_v6, icmp = null }
    in-115  = { rule = 115, egress = false, protocol = "58", from = 0, to = 0, v4 = null, v6 = "::/0", icmp = 2 }
    in-120  = { rule = 120, egress = false, protocol = "tcp", from = 1024, to = 65535, v4 = null, v6 = "::/0", icmp = null }
    out-100 = { rule = 100, egress = true, protocol = "-1", from = 0, to = 0, v4 = "10.32.0.0/12", v6 = null, icmp = null }
    out-105 = { rule = 105, egress = true, protocol = "-1", from = 0, to = 0, v4 = null, v6 = local.prod_v6, icmp = null }
    out-120 = { rule = 120, egress = true, protocol = "tcp", from = 80, to = 80, v4 = null, v6 = "::/0", icmp = null }
    out-125 = { rule = 125, egress = true, protocol = "tcp", from = 443, to = 443, v4 = null, v6 = "::/0", icmp = null }
  }
}

resource "aws_network_acl_rule" "private" {
  for_each        = local.acl_private
  network_acl_id  = aws_network_acl.private.id
  rule_number     = each.value.rule
  egress          = each.value.egress
  protocol        = each.value.protocol
  rule_action     = "allow"
  from_port       = each.value.from
  to_port         = each.value.to
  cidr_block      = each.value.v4
  ipv6_cidr_block = each.value.v6
  icmp_type       = each.value.icmp
  icmp_code       = each.value.icmp == null ? null : -1
}
TF
cat > /root/cloud/overlap.tf <<'TF'
# vpc-x and vpc-y keep 10.0.0.0/16 (non-routable: it overlaps). Each also gets a routable range from the address
# plan, which nothing else uses, and a private NAT gateway there that every connection out of the VPC leaves from.
locals {
  routable = { x = module.plan.vpcs["vpc-x-routable"], y = module.plan.vpcs["vpc-y-routable"] }
}

resource "aws_vpc_ipv4_cidr_block_association" "routable" {
  for_each   = local.routable
  vpc_id     = aws_vpc.legacy[each.key].id
  cidr_block = each.value
}

resource "aws_subnet" "routable" {
  for_each          = local.routable
  vpc_id            = aws_vpc_ipv4_cidr_block_association.routable[each.key].vpc_id
  cidr_block        = aws_vpc_ipv4_cidr_block_association.routable[each.key].cidr_block
  availability_zone = "us-east-1a"
  tags              = { Name = "${local.legacy[each.key]}-routable" }
}

# private: no Elastic IP address, never toward an internet gateway; it takes its address from its subnet
resource "aws_nat_gateway" "private" {
  for_each          = local.routable
  connectivity_type = "private"
  subnet_id         = aws_subnet.routable[each.key].id
  tags              = { Name = "nat${each.key}" }
}

# the app subnet's own route table: vpc-prod's range through the NAT gateway (the VPC's own ranges stay local)
resource "aws_route_table" "legacy_app" {
  for_each = local.legacy
  vpc_id   = aws_vpc.legacy[each.key].id
  tags     = { Name = "${each.value}-app" }
}

resource "aws_route" "app_to_prod" {
  for_each               = local.legacy
  route_table_id         = aws_route_table.legacy_app[each.key].id
  destination_cidr_block = aws_vpc.prod.cidr_block
  nat_gateway_id         = aws_nat_gateway.private[each.key].id
}

resource "aws_route_table_association" "legacy_app" {
  for_each       = local.legacy
  subnet_id      = aws_subnet.legacy[each.key].id
  route_table_id = aws_route_table.legacy_app[each.key].id
}
TF
cat > /root/cloud/transit.tf <<'TF'
resource "aws_ec2_transit_gateway" "tgw" {
  default_route_table_association = "disable"
  default_route_table_propagation = "disable"
  tags                            = { Name = "tgw" }
  timeouts {
    create = "3m"
    delete = "3m"
  }
}

resource "aws_ec2_transit_gateway_route_table" "main" {
  transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  tags               = { Name = "tgw-rt" }
}

# vpc-prod attaches in its two private subnets (one per zone); vpc-x and vpc-y in their routable subnets
locals {
  tgw_attach = {
    prod = { name = "vpc-prod", vpc = aws_vpc.prod.id, subnets = [for s in aws_subnet.private : s.id] }
    x    = { name = "vpc-x", vpc = aws_vpc.legacy["x"].id, subnets = [aws_subnet.routable["x"].id] }
    y    = { name = "vpc-y", vpc = aws_vpc.legacy["y"].id, subnets = [aws_subnet.routable["y"].id] }
  }
}

resource "aws_ec2_transit_gateway_vpc_attachment" "vpc" {
  for_each           = local.tgw_attach
  transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  vpc_id             = each.value.vpc
  subnet_ids         = each.value.subnets
  tags               = { Name = each.value.name }
}

resource "aws_ec2_transit_gateway_route_table_association" "vpc" {
  for_each                       = local.tgw_attach
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.vpc[each.key].id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.main.id
}

# only vpc-prod's range is learned; the two 10.0.0.0/16 VPCs never propagate
resource "aws_ec2_transit_gateway_route_table_propagation" "prod" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.vpc["prod"].id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.main.id
}

resource "aws_ec2_transit_gateway_route" "routable" {
  for_each                       = local.routable
  destination_cidr_block         = each.value
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.vpc[each.key].id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.main.id
}

# the routable subnet (the NAT gateway's, and the attachment's): vpc-prod through the transit gateway
resource "aws_route_table" "legacy_routable" {
  for_each = local.routable
  vpc_id   = aws_vpc.legacy[each.key].id
  tags     = { Name = "${local.legacy[each.key]}-routable" }
}

resource "aws_route" "routable_to_prod" {
  for_each               = local.routable
  route_table_id         = aws_route_table.legacy_routable[each.key].id
  destination_cidr_block = aws_vpc.prod.cidr_block
  transit_gateway_id     = aws_ec2_transit_gateway.tgw.id
  depends_on             = [aws_ec2_transit_gateway_vpc_attachment.vpc]
}

resource "aws_route_table_association" "legacy_routable" {
  for_each       = local.routable
  subnet_id      = aws_subnet.routable[each.key].id
  route_table_id = aws_route_table.legacy_routable[each.key].id
}

# vpc-prod's way back: each routable range through the transit gateway, in the main route table its private
# subnets use
resource "aws_route" "prod_to_routable" {
  for_each               = local.routable
  route_table_id         = aws_vpc.prod.main_route_table_id
  destination_cidr_block = each.value
  transit_gateway_id     = aws_ec2_transit_gateway.tgw.id
  depends_on             = [aws_ec2_transit_gateway_vpc_attachment.vpc]
}
TF
cat > /root/cloud/overlap-web.tf <<'TF'
# vmx and vmy arrive from their NAT gateways' addresses, in the routable ranges: allow HTTP from those ranges only
resource "aws_security_group_rule" "web_from_routable" {
  security_group_id = aws_security_group.web.id
  type              = "ingress"
  protocol          = "tcp"
  from_port         = 80
  to_port           = 80
  cidr_blocks       = values(local.routable)
}
TF
cat > /root/analytics/providers.tf <<'TF'
# The AWS provider, talking to the lab's own API (moto on api, port 5000) instead of AWS. The keys are
# placeholders moto accepts; the skip_ settings stop the provider from asking AWS who you are.
terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "6.75.0"
    }
  }
}

provider "aws" {
  region                      = "us-east-1"
  access_key                  = "pyite"
  secret_key                  = "pyite"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true
  skip_region_validation      = true
  max_retries                 = 1
  endpoints {
    ec2   = "http://api:5000"
    elbv2 = "http://api:5000"
    sts   = "http://api:5000"
  }
}
TF
cat > /root/analytics/main.tf <<'TF'
# The analytics team's network: one VPC for the order-history warehouse, in us-east-1, with a subnet in each of two
# zones. Its range is given out by hand (the address plan's extra input), and the plan checks it with the rest.
# The module's inputs are copied from ../cloud/plan.tf.
module "plan" {
  source       = "../cloud/modules/address-plan"
  cloud_block  = "10.32.0.0/12"
  regions      = ["us-east-1", "us-west-2"]
  environments = ["prod", "staging", "dev"]
  zones        = ["a", "b", "c"]
  reserved     = { datacenter = "10.0.0.0/12" }
  extra = {
    "vpc-x-routable" = "10.39.1.0/24"
    "vpc-y-routable" = "10.39.2.0/24"
    # us-east-1's last spare /16: no VPC in the console uses it
    "analytics" = "10.39.0.0/16"
  }
}

resource "aws_vpc" "analytics" {
  cidr_block = module.plan.vpcs["analytics"]
  tags       = { Name = "vpc-analytics" }
}

resource "aws_subnet" "analytics" {
  for_each          = { a = "us-east-1a", b = "us-east-1b" }
  vpc_id            = aws_vpc.analytics.id
  cidr_block        = cidrsubnet(aws_vpc.analytics.cidr_block, 4, index(["a", "b"], each.key))
  availability_zone = each.value
  tags              = { Name = "analytics-${each.key}" }
}
TF

# cloud-show: what the cloud's API holds, in a few lines (the lab's stand-in for the AWS CLI's describe- calls)
cat > /usr/local/bin/cloud-show <<'SH'
#!/opt/pyite/venv/bin/python3
"""cloud-show vpcs | rtables | ranges | nat | tgw | routes: what the lab's cloud API (moto on api) holds."""
import sys
import boto3
kw = dict(endpoint_url="http://api:5000", region_name="us-east-1", aws_access_key_id="pyite",
          aws_secret_access_key="pyite")
e = boto3.client("ec2", **kw)
def name(o):
    return next((t["Value"] for t in (o.get("Tags") or o.get("TagSet") or []) if t["Key"] == "Name"), "")
what = sys.argv[1] if len(sys.argv) > 1 else "vpcs"
if what == "vpcs":
    subnets = e.describe_subnets()["Subnets"]
    enis = e.describe_network_interfaces()["NetworkInterfaces"]
    for v in sorted(e.describe_vpcs()["Vpcs"], key=name):
        cidrs = [a["CidrBlock"] for a in v.get("CidrBlockAssociationSet", [])
                 if a.get("CidrBlockState", {}).get("State") == "associated"]
        v6 = [a["Ipv6CidrBlock"] for a in v.get("Ipv6CidrBlockAssociationSet", [])
              if a.get("Ipv6CidrBlockState", {}).get("State") == "associated"]
        print(f"{name(v) or '(no name)'} {v['VpcId']}: {' '.join(cidrs + v6)}")
        for s in sorted((s for s in subnets if s["VpcId"] == v["VpcId"]), key=lambda s: s["CidrBlock"]):
            s6 = [a["Ipv6CidrBlock"] for a in s.get("Ipv6CidrBlockAssociationSet", [])]
            print(f"  subnet {name(s) or s['SubnetId']} {s['CidrBlock']}{' ' + ' '.join(s6) if s6 else ''} "
                  f"in {s['AvailabilityZone']}, {s['AvailableIpAddressCount']} addresses free")
            for n in (n for n in enis if n["SubnetId"] == s["SubnetId"]):
                ips = [a["PrivateIpAddress"] for a in n.get("PrivateIpAddresses", [])]
                ips += [a["Ipv6Address"] for a in n.get("Ipv6Addresses", [])]
                print(f"    interface {name(n) or n['NetworkInterfaceId']} {' '.join(ips)}")
elif what == "nat":
    for n in e.describe_nat_gateways()["NatGateways"]:
        if n.get("State") in ("deleted", "deleting"):
            continue
        ads = ", ".join(a.get("PrivateIp", "") + (f" (public {a['PublicIp']})" if a.get("PublicIp") else "")
                        for a in n.get("NatGatewayAddresses", []))
        print(f"{name(n) or n['NatGatewayId']} {n['NatGatewayId']} {n.get('ConnectivityType', 'public')} "
              f"{n['State']} in {n['SubnetId']}: {ads}")
elif what in ("tgw", "routes"):
    rts = {r["TransitGatewayRouteTableId"]: name(r) or r["TransitGatewayRouteTableId"]
           for r in e.describe_transit_gateway_route_tables()["TransitGatewayRouteTables"] if r["State"] != "deleted"}
    atts = [a for a in e.describe_transit_gateway_attachments()["TransitGatewayAttachments"]
            if a["State"] not in ("deleted", "deleting")]
    vpcs = {v["VpcId"]: name(v) for v in e.describe_vpcs()["Vpcs"]}
    kinds = {a["TransitGatewayAttachmentId"]: vpcs.get(a["ResourceId"], a["ResourceId"]) for a in atts}
    if what == "tgw":
        for a in atts:
            aid = a["TransitGatewayAttachmentId"]
            assoc = [rn for rid, rn in rts.items() if any(x["TransitGatewayAttachmentId"] == aid for x in
                     e.get_transit_gateway_route_table_associations(TransitGatewayRouteTableId=rid)["Associations"])]
            prop = [rn for rid, rn in rts.items() if any(x["TransitGatewayAttachmentId"] == aid for x in
                    e.get_transit_gateway_route_table_propagations(TransitGatewayRouteTableId=rid)[
                        "TransitGatewayRouteTablePropagations"])]
            print(f"{aid} {a['ResourceType']} {kinds[aid]}: associated with {', '.join(assoc) or 'none'}; "
                  f"propagates to {', '.join(prop) or 'none'}")
    else:
        for rid, rn in rts.items():
            rs = e.search_transit_gateway_routes(TransitGatewayRouteTableId=rid,
                                                 Filters=[{"Name": "type", "Values": ["static"]}])["Routes"]
            if not rs:
                print(f"{rn}: no static routes")
            for r in rs:
                ta = r.get("TransitGatewayAttachments") or []
                ta = [ta] if isinstance(ta, dict) else ta
                aid = (ta[0] if ta else {}).get("TransitGatewayAttachmentId", "")
                print(f"{rn}: {r['DestinationCidrBlock']} static -> "
                      + (f"{aid} ({kinds.get(aid, '?')})" if aid else "blackhole"))
elif what == "rtables":
    # every route table with its subnets (explicit, and implicit for the main one) and its routes, by target name
    vpcs = {v["VpcId"]: name(v) or v["VpcId"] for v in e.describe_vpcs()["Vpcs"]}
    subnets = {s["SubnetId"]: s for s in e.describe_subnets()["Subnets"]}
    rts = [r for r in e.describe_route_tables()["RouteTables"] if r["VpcId"] in vpcs]
    explicit = {a["SubnetId"] for r in rts for a in r.get("Associations", []) if a.get("SubnetId")}
    names = {}
    for g in e.describe_internet_gateways()["InternetGateways"]:
        names[g["InternetGatewayId"]] = name(g)
    for g in e.describe_egress_only_internet_gateways()["EgressOnlyInternetGateways"]:
        names[g["EgressOnlyInternetGatewayId"]] = name(g)
    for g in e.describe_nat_gateways()["NatGateways"]:
        names[g["NatGatewayId"]] = name(g)
    for g in e.describe_transit_gateways()["TransitGateways"]:
        names[g["TransitGatewayId"]] = name(g)
    def is_main(r):
        return any(a.get("Main") for a in r.get("Associations", []))
    for r in sorted(rts, key=lambda r: (vpcs[r["VpcId"]], not is_main(r), name(r))):
        subs = [name(subnets[a["SubnetId"]]) or a["SubnetId"] for a in r.get("Associations", [])
                if a.get("SubnetId") in subnets]
        if is_main(r):
            subs += [f"{name(s) or s['SubnetId']} (implicit)" for s in subnets.values()
                     if s["VpcId"] == r["VpcId"] and s["SubnetId"] not in explicit]
        print(f"{vpcs[r['VpcId']]} {name(r) or 'main'}{' (main)' if is_main(r) else ''} {r['RouteTableId']}: "
              f"subnets {', '.join(sorted(subs)) or 'none'}")
        for rt in r.get("Routes", []):
            dst = rt.get("DestinationCidrBlock") or rt.get("DestinationIpv6CidrBlock") or rt.get("DestinationPrefixListId")
            t = next((rt[k] for k in ("GatewayId", "EgressOnlyInternetGatewayId", "NatGatewayId", "TransitGatewayId",
                                       "NetworkInterfaceId", "VpcPeeringConnectionId") if rt.get(k)), "?")
            print(f"  {dst} -> {t}" + (f" ({names[t]})" if names.get(t) else ""))
elif what == "ranges":
    # every IPv4 range of every VPC, the first one (primary) and any associated later (secondary), lowest first,
    # each with the other VPCs' ranges that share an address with it: what an address manager would list
    import ipaddress
    rows = []
    for v in e.describe_vpcs()["Vpcs"]:
        for a in v.get("CidrBlockAssociationSet", []):
            if a.get("CidrBlockState", {}).get("State") == "associated":
                rows.append((name(v) or v["VpcId"], v["VpcId"], ipaddress.ip_network(a["CidrBlock"]),
                             "primary" if a["CidrBlock"] == v["CidrBlock"] else "secondary"))
    for n, vid, net, kind in sorted(rows, key=lambda r: (r[2], r[0])):
        clash = [f"{m} {o}" for m, wid, o, _ in rows if wid != vid and net.overlaps(o)]
        print(f"{n} {net} {kind}: overlaps {', '.join(clash) or 'nothing'}")
else:
    sys.exit("usage: cloud-show vpcs | rtables | ranges | nat | tgw | routes")
SH
chmod 755 /usr/local/bin/cloud-show

# the lab's start: the code above, applied once (api answers within a few seconds of starting)
echo "pyite-start: waiting for the cloud API on api"
end=$((SECONDS + 90))
until curl -s -m 3 -o /dev/null http://api:5000/; do
  [ $SECONDS -ge $end ] && { echo "pyite-start: api did not answer in 90 s"; exit 1; }
  sleep 1
done
cd /root/cloud || exit 1
echo "pyite-start: tofu init"
timeout -k 30 120 tofu init -input=false -no-color >/var/log/cloud-init.log 2>&1 \
  || { echo "pyite-start: tofu init did not finish in 120 s"; exit 1; }
echo "pyite-start: tofu apply (Halden Outfitters' cloud)"
timeout -k 30 300 tofu apply -auto-approve -input=false -no-color >>/var/log/cloud-init.log 2>&1 \
  || { echo "pyite-start: tofu apply did not finish in 300 s"; exit 1; }

# The night shift's console work (the lab's stand-in: API calls, as the console makes them)
echo "pyite-start: the console change"
timeout -k 10 60 /opt/pyite/venv/bin/python3 - <<'PY' >>/var/log/cloud-init.log 2>&1 || echo "pyite-start: the console change failed"
import boto3
e = boto3.client("ec2", endpoint_url="http://api:5000", region_name="us-east-1", aws_access_key_id="pyite",
                 aws_secret_access_key="pyite")
sub = e.describe_subnets(Filters=[{"Name": "tag:Name", "Values": ["b-public"]}])["Subnets"][0]["SubnetId"]
for rt in e.describe_route_tables()["RouteTables"]:
    for a in rt["Associations"]:
        if a.get("SubnetId") == sub:
            e.disassociate_route_table(AssociationId=a["RouteTableAssociationId"])
            print("disassociated", sub, "from", rt["RouteTableId"])
PY

# the analytics team's working directory, initialized as they left it
cd /root/analytics || exit 1
echo "pyite-start: tofu init (the analytics team's code)"
timeout -k 30 120 tofu init -input=false -no-color >>/var/log/cloud-init.log 2>&1 \
  || echo "pyite-start: tofu init in /root/analytics did not finish in 120 s"
touch /root/cloud/.ready
echo "pyite-start: ready"
