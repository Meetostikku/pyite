#!/bin/bash
# Task 2: prod's and dev's subnets send everything that isn't local to the transit gateway. The route goes inline
# in network.tf's aws_route_table "spoke" (a dynamic block for prod and dev only): the AWS provider can't mix
# inline routes with aws_route resources on one table.
f=/root/cloud/network.tf
if ! grep -q 'dynamic "route"' "$f"; then
  awk '{print}
       /tags     = \{ Name = "rt-\$\{each.key\}" \}/ {
         print "  dynamic \"route\" {"
         print "    for_each = contains([\"prod\", \"dev\"], each.key) ? [\"0.0.0.0/0\"] : []"
         print "    content {"
         print "      cidr_block         = route.value"
         print "      transit_gateway_id = aws_ec2_transit_gateway.tgw.id"
         print "    }"
         print "  }"
       }' "$f" > /tmp/network.tf && mv /tmp/network.tf "$f"
fi
cd /root/cloud && timeout -k 30 300 tofu apply -no-color -input=false -auto-approve || { echo "tofu apply did not finish in 300 s"; exit 1; }
