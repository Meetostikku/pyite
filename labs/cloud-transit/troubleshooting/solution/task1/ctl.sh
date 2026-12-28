#!/bin/bash
# Ticket 1: dev's attachment propagated its range into rt-spokes instead of tgw-rt, so the tables that look up
# traffic toward dev (tgw-rt: shared, egress) had no route to it. Propagate into tgw-rt, as the other VPCs do.
sed -i 's|transit_gateway_route_table_id = each.key == "dev" ? aws_ec2_transit_gateway_route_table.spokes.id : aws_ec2_transit_gateway_route_table.main.id|transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.main.id|' /root/cloud/transit.tf
cd /root/cloud && timeout -k 30 300 tofu apply -no-color -input=false -auto-approve || { echo "tofu apply did not finish in 300 s"; exit 1; }
