#!/bin/bash
# Task 1: Azure's VPN gateway as a customer gateway (192.0.2.10, AS 65515), a VPN connection on the transit gateway,
# and its attachment associated with tgw-rt and propagating to it
cat > /root/cloud/vpn-azure.tf <<'TF'
# Azure's VPN gateway, instance 0, as the AWS side knows it: its public address and Azure's AS
resource "aws_customer_gateway" "azure" {
  bgp_asn    = 65515
  ip_address = "192.0.2.10"
  type       = "ipsec.1"
  tags       = { Name = "azure" }
}

# A site-to-site VPN connection on the transit gateway: two tunnels, dynamic routing (BGP). Each tunnel's inside
# range comes from the part of 169.254.0.0/16 Azure accepts for BGP (169.254.21.0 to 169.254.22.255)
resource "aws_vpn_connection" "azure" {
  customer_gateway_id   = aws_customer_gateway.azure.id
  transit_gateway_id    = aws_ec2_transit_gateway.tgw.id
  type                  = "ipsec.1"
  tunnel1_inside_cidr   = "169.254.21.0/30"
  tunnel1_preshared_key = "kestrel_azure1_lab_only_6c1a"
  tunnel2_inside_cidr   = "169.254.22.0/30"
  tunnel2_preshared_key = "kestrel_azure2_lab_only_2f9d"
  tags                  = { Name = "vpn-azure" }
}

resource "aws_ec2_transit_gateway_route_table_association" "azure" {
  transit_gateway_attachment_id  = aws_vpn_connection.azure.transit_gateway_attachment_id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.main.id
}

resource "aws_ec2_transit_gateway_route_table_propagation" "azure" {
  transit_gateway_attachment_id  = aws_vpn_connection.azure.transit_gateway_attachment_id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.main.id
}
TF
cd /root/cloud && timeout -k 30 300 tofu apply -auto-approve -input=false -no-color
