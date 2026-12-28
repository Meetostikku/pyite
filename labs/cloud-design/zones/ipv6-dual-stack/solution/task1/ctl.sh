#!/bin/bash
# Task 1: vpc-prod becomes dual stack. prod.tf is written again with the same resources and names as before, and
# IPv6 added: an Amazon-provided /56 for the VPC, a /64 per subnet (number 0 and 1 for the private subnets, 240 and
# 241 for the public ones, as in the IPv4 plan), host number 10 of its subnet's /64 for each VM, and two security
# group rules for IPv6: ICMPv6 from the VPC's own IPv6 range in, everything out.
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
cd /root/cloud || exit 1
# first the VPC and the subnets, so their IPv6 blocks are known; then everything, the interfaces' addresses included
timeout -k 30 300 tofu apply -auto-approve -input=false -no-color -target=aws_subnet.private -target=aws_subnet.public || { echo "tofu apply did not finish in 300 s"; exit 1; }
timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
