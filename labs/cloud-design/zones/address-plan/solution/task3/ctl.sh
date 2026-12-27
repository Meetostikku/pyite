#!/bin/bash
# Task 3: vpc-prod from the plan, a private and a public subnet in each of two zones, and the two VMs' interfaces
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
cd /root/cloud || exit 1
timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
