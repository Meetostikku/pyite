#!/bin/bash
# Task 2: the spokes' way to the Internet will be the egress VPC: a static default route in rt-spokes to its
# attachment, and a blackhole for 10.0.0.0/8 so the default route can't carry prod's packets to dev
cat > /root/cloud/segments-egress.tf <<'TF'
resource "aws_ec2_transit_gateway_route" "spokes_default" {
  destination_cidr_block         = "0.0.0.0/0"
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.vpc["egress"].id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.spokes.id
}

# more specific than the default route, less specific than shared's 10.3.0.0/16: dev's and prod's ranges, and
# any other 10.x range, are dropped in rt-spokes instead of going to the egress VPC
resource "aws_ec2_transit_gateway_route" "spokes_no_10" {
  destination_cidr_block         = "10.0.0.0/8"
  blackhole                      = true
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.spokes.id
}
TF
cd /root/cloud && timeout -k 30 300 tofu apply -no-color -input=false -auto-approve || { echo "tofu apply did not finish in 300 s"; exit 1; }
