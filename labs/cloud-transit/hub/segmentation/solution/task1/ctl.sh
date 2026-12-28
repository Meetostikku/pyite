#!/bin/bash
# Task 1: a second route table, rt-spokes, for prod and dev. Their attachments are associated with it; only
# shared and the VPN propagate into it. tgw-rt keeps shared, egress and the VPN, and every range.
cat > /root/cloud/segments.tf <<'TF'
# rt-spokes: the table prod's and dev's packets are looked up in. It learns only shared's range and the data
# center's, so prod and dev have no route to each other.
resource "aws_ec2_transit_gateway_route_table" "spokes" {
  transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  tags               = { Name = "rt-spokes" }
}

resource "aws_ec2_transit_gateway_route_table_propagation" "spokes_shared" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.vpc["shared"].id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.spokes.id
}

resource "aws_ec2_transit_gateway_route_table_propagation" "spokes_vpn" {
  transit_gateway_attachment_id  = aws_vpn_connection.dc.transit_gateway_attachment_id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.spokes.id
}
TF
# prod and dev are associated with rt-spokes from now on; the others stay with tgw-rt
awk '/route_table_association" "vpc"/ {a = 1}
     a && /transit_gateway_route_table_id/ {
       sub(/= .*/, "= contains([\"prod\", \"dev\"], each.key) ? aws_ec2_transit_gateway_route_table.spokes.id : aws_ec2_transit_gateway_route_table.main.id"); a = 0 }
     {print}' /root/cloud/transit.tf > /tmp/transit.tf && mv /tmp/transit.tf /root/cloud/transit.tf
cd /root/cloud && timeout -k 30 300 tofu apply -no-color -input=false -auto-approve || { echo "tofu apply did not finish in 300 s"; exit 1; }
