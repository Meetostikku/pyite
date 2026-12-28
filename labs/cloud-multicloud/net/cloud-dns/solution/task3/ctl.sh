#!/bin/bash
# Task 3: each VPN gets a transit gateway route table of its own, which only vpc-app propagates into: the data
# center and Azure each learn vpc-app's range and no longer each other's. tgw-rt keeps vpc-app's association and
# the propagations of both VPNs, so vpc-app still reaches both.
cat > /root/cloud/segments.tf <<'TF'
# One route table per VPN: what a VPN's attachment is associated with is what its BGP peers are sent
resource "aws_ec2_transit_gateway_route_table" "dc" {
  transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  tags               = { Name = "tgw-rt-dc" }
}

resource "aws_ec2_transit_gateway_route_table" "azure" {
  transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  tags               = { Name = "tgw-rt-azure" }
}

# vpc-app's range, and only it, in each VPN's table
resource "aws_ec2_transit_gateway_route_table_propagation" "app_to_dc" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.app.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.dc.id
}

resource "aws_ec2_transit_gateway_route_table_propagation" "app_to_azure" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.app.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.azure.id
}
TF
cd /root/cloud || exit 1
# each VPN's association moves from tgw-rt to its own table
sed -i '/resource "aws_ec2_transit_gateway_route_table_association" "dc"/,/^}/ s/aws_ec2_transit_gateway_route_table\.main\.id/aws_ec2_transit_gateway_route_table.dc.id/' vpn-dc.tf
sed -i '/resource "aws_ec2_transit_gateway_route_table_association" "azure"/,/^}/ s/aws_ec2_transit_gateway_route_table\.main\.id/aws_ec2_transit_gateway_route_table.azure.id/' vpn-azure.tf
timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
