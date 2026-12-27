#!/bin/bash
# Ticket 3: the tidy-up of ipv6-edge.tf gave both route tables the same IPv6 default route, to the internet gateway.
# web1 and web2's IPv6 went out through igw-prod, and the replies came back by the Internet's route for the private
# subnets, through the egress-only internet gateway, which had never seen those connections start and dropped them.
# Keep one resource, but give each route table its own target: the main route table the egress-only internet gateway.
cat > /root/cloud/ipv6-edge.tf <<'TF'
resource "aws_egress_only_internet_gateway" "prod" {
  vpc_id = aws_vpc.prod.id
  tags   = { Name = "eigw-prod" }
}

# The IPv6 default route of both route tables in one resource, each with its own gateway: the main route table
# (a-private, b-private) out through the egress-only internet gateway, nothing started outside comes in; rt-public
# (a-public, b-public) both ways through the internet gateway, as its IPv4 goes.
locals {
  ipv6_default = {
    main   = { table = aws_vpc.prod.main_route_table_id, igw = null, eigw = aws_egress_only_internet_gateway.prod.id }
    public = { table = aws_route_table.public.id, igw = aws_internet_gateway.prod.id, eigw = null }
  }
}

resource "aws_route" "default6" {
  for_each                    = local.ipv6_default
  route_table_id              = each.value.table
  destination_ipv6_cidr_block = "::/0"
  gateway_id                  = each.value.igw
  egress_only_gateway_id      = each.value.eigw
}
TF
cd /root/cloud || exit 1
timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
