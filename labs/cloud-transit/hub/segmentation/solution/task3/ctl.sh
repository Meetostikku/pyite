#!/bin/bash
# Task 3: every internal range in one list. The managed prefix list internal-ranges is made from
# local.internal_ranges, and so is one blackhole route per range in rt-spokes (the lab's API has no transit
# gateway prefix list references). Task 2's 10.0.0.0/8 blackhole becomes the list's first entry (moved block).
cat > /root/cloud/segments-guard.tf <<'TF'
# Task 3: the company's internal ranges, written once. The managed prefix list is what other route tables and
# security groups can refer to; the blackhole routes below are made from the same list.
locals {
  internal_ranges = ["10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16"]
}

resource "aws_ec2_managed_prefix_list" "internal" {
  name           = "internal-ranges"
  address_family = "IPv4"
  max_entries    = 5
  dynamic "entry" {
    for_each = local.internal_ranges
    content {
      cidr        = entry.value
      description = "internal range (RFC 1918)"
    }
  }
}

# One blackhole per internal range in rt-spokes. In AWS a single prefix list reference in rt-spokes does this
# (aws_ec2_transit_gateway_prefix_list_reference, blackhole = true); the lab's API doesn't have that call, so
# the code expands the same list into one route per entry.
resource "aws_ec2_transit_gateway_route" "spokes_guard" {
  for_each                       = toset(local.internal_ranges)
  destination_cidr_block         = each.value
  blackhole                      = true
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.spokes.id
}

# the 10.0.0.0/8 blackhole from Task 2 is now the list's first entry: move it in the state instead of
# deleting and creating the same route
moved {
  from = aws_ec2_transit_gateway_route.spokes_no_10
  to   = aws_ec2_transit_gateway_route.spokes_guard["10.0.0.0/8"]
}
TF
awk '/resource "aws_ec2_transit_gateway_route" "spokes_no_10"/ {s = 1}
     s && /^}/ {s = 0; next}
     !s {print}' /root/cloud/segments-egress.tf > /tmp/e.tf && mv /tmp/e.tf /root/cloud/segments-egress.tf
cd /root/cloud && timeout -k 30 300 tofu apply -no-color -input=false -auto-approve || { echo "tofu apply did not finish in 300 s"; exit 1; }
