#!/bin/bash
# Ticket 2: a blackhole for 10.3.1.0/24 in rt-spokes, meant for the data center's retired subnet, is more specific
# than shared's propagated 10.3.0.0/16 and drops the spokes' traffic to shared1. Remove it.
awk '/resource "aws_ec2_transit_gateway_route" "spokes_old_services"/ {skip = 1}
     skip && /^}/ {skip = 0; next}
     !skip {print}' /root/cloud/segments.tf | sed '/^# the old services subnet in the data center, retired last night$/d' > /tmp/segments.tf \
  && mv /tmp/segments.tf /root/cloud/segments.tf
cd /root/cloud && timeout -k 30 300 tofu apply -no-color -input=false -auto-approve || { echo "tofu apply did not finish in 300 s"; exit 1; }
