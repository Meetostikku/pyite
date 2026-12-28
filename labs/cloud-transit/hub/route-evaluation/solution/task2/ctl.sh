#!/bin/bash
# Task 2: a static route for the moved subnet, 10.3.1.0/24, to vpc-shared's attachment: static outranks the
# VPN-propagated route for the same prefix
cat > /root/cloud/routes.tf <<'TF'
# shared's subnet 10.3.1.0/24 has moved from the data center to vpc-shared, but the data center still
# announces it over the VPN until its change window. A static route ranks above every propagated route.
resource "aws_ec2_transit_gateway_route" "shared_moved" {
  destination_cidr_block         = "10.3.1.0/24"
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.vpc["shared"].id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.main.id
}
TF
cd /root/cloud && timeout -k 30 300 tofu apply -no-color -input=false -auto-approve || { echo "tofu apply did not finish in 300 s"; exit 1; }
