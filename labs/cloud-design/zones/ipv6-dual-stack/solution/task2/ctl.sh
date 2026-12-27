#!/bin/bash
# Task 2: an egress-only internet gateway for the private subnets' IPv6 (in each zone's private route table), and
# ::/0 to the internet gateway for the public subnets (rt-public)
cat > /root/cloud/ipv6-edge.tf <<'TF'
resource "aws_egress_only_internet_gateway" "prod" {
  vpc_id = aws_vpc.prod.id
  tags   = { Name = "eigw-prod" }
}

# a-private and b-private: out to the IPv6 Internet, nothing started from outside comes in; one route in each zone's
# private route table
resource "aws_route" "private_default6" {
  for_each                    = aws_route_table.private
  route_table_id              = each.value.id
  destination_ipv6_cidr_block = "::/0"
  egress_only_gateway_id      = aws_egress_only_internet_gateway.prod.id
}

# a-public and b-public: IPv6 both ways through the internet gateway, as their IPv4 already goes
resource "aws_route" "public_default6" {
  route_table_id              = aws_route_table.public.id
  destination_ipv6_cidr_block = "::/0"
  gateway_id                  = aws_internet_gateway.prod.id
}
TF
cd /root/cloud || exit 1
timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
