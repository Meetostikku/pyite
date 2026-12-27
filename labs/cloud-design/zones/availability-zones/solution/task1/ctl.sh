#!/bin/bash
# Task 1: an internet gateway for vpc-prod, and a public route table for the two public subnets (one per zone)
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
cd /root/cloud || exit 1
timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
