#!/bin/bash
# Ticket 2: the analytics team took 10.39.0.0/16 by hand, but 10.39.1.0/24 and 10.39.2.0/24 are already the inherited
# VPCs' routable ranges (secondary ranges of vpc-x and vpc-y), so the address plan refused it. Give the team a range
# the plan itself hands out: a fourth environment, analytics, which takes us-east-1's fourth /16, 10.35.0.0/16. Record
# it in the plan the cloud code uses, apply that, then apply the team's code.
sed -i 's|^  environments = \["prod", "staging", "dev"\]$|  environments = ["prod", "staging", "dev", "analytics"]|' \
  /root/cloud/plan.tf /root/analytics/main.tf
grep -q '"analytics"\]' /root/cloud/plan.tf || { echo "plan.tf has no environments line to change"; exit 1; }
sed -i '/# us-east-1.s last spare \/16/d; /"analytics" = "10.39.0.0\/16"/d' /root/analytics/main.tf
sed -i 's|module.plan.vpcs\["analytics"\]|module.plan.vpcs["us-east-1-analytics"]|' /root/analytics/main.tf
cd /root/cloud || exit 1
timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
cd /root/analytics || exit 1
timeout -k 30 120 tofu init -input=false -no-color >/dev/null || { echo "tofu init did not finish in 120 s"; exit 1; }
timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
