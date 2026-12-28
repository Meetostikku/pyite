#!/bin/bash
# Task 1: the customer gateway and the VPN connection, with the VPN's attachment associated with tgw-rt and
# propagating to it
cat > /root/cloud/vpn.tf <<'TF'
# The data center's VPN router, as the cloud knows it: its public address and its AS
resource "aws_customer_gateway" "dc" {
  bgp_asn    = 65010
  ip_address = "198.51.100.10"
  type       = "ipsec.1"
  tags       = { Name = "dc" }
}

# A site-to-site VPN connection on the transit gateway: two tunnels, dynamic routing (BGP)
resource "aws_vpn_connection" "dc" {
  customer_gateway_id = aws_customer_gateway.dc.id
  transit_gateway_id  = aws_ec2_transit_gateway.tgw.id
  type                = "ipsec.1"
  tags                = { Name = "vpn-dc" }
}

resource "aws_ec2_transit_gateway_route_table_association" "vpn" {
  transit_gateway_attachment_id  = aws_vpn_connection.dc.transit_gateway_attachment_id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.main.id
}

resource "aws_ec2_transit_gateway_route_table_propagation" "vpn" {
  transit_gateway_attachment_id  = aws_vpn_connection.dc.transit_gateway_attachment_id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.main.id
}
TF
cd /root/cloud && tofu apply -auto-approve -input=false -no-color
