#!/bin/bash
# Ticket 3: only prod's subnet route table had the default route to the transit gateway; dev's had none, so dev's
# Internet traffic never left its VPC. Give dev the same route.
sed -i 's|for_each = contains(\["prod"\], each.key) ? \["0.0.0.0/0"\] : \[\]|for_each = contains(["prod", "dev"], each.key) ? ["0.0.0.0/0"] : []|' /root/cloud/network.tf
cd /root/cloud && timeout -k 30 300 tofu apply -no-color -input=false -auto-approve || { echo "tofu apply did not finish in 300 s"; exit 1; }
