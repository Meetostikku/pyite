#!/bin/bash
# Task 1: each inherited VPC gets its routable range from the address plan as a second range, a subnet that fills
# it, and a private NAT gateway in that subnet; the app subnet sends traffic for vpc-prod to the NAT gateway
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
cd /root/cloud || exit 1
timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
