#!/bin/bash
# Task 2: a transit gateway with one route table, tgw-rt, and no default association or propagation. All three VPCs
# are attached and associated; only vpc-prod propagates. The routable ranges are static routes, and each side's
# subnet route tables send the other side's range to the transit gateway.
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

# vpc-prod's way back: each routable range through the transit gateway, in each zone's private route table
resource "aws_route" "prod_to_routable" {
  for_each = {
    for p in setproduct(keys(local.routable), keys(aws_route_table.private)) : "${p[0]}-${p[1]}" => p
  }
  route_table_id         = aws_route_table.private[each.value[1]].id
  destination_cidr_block = local.routable[each.value[0]]
  transit_gateway_id     = aws_ec2_transit_gateway.tgw.id
  depends_on             = [aws_ec2_transit_gateway_vpc_attachment.vpc]
}
TF
cd /root/cloud || exit 1
timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
