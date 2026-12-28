#!/bin/bash
# Task 4: the inherited VPCs keep 10.0.0.0/16, which can't go in the plan; their routable ranges come from the
# spare /16 of us-east-1, 10.39.0.0/16, and are recorded as extra ranges the plan checks
cat > /root/cloud/plan.tf <<'TF'
# Halden Outfitters' address plan: 10.32.0.0/12 for the cloud, the data center keeps 10.0.0.0/12
module "plan" {
  source       = "./modules/address-plan"
  cloud_block  = "10.32.0.0/12"
  regions      = ["us-east-1", "us-west-2"]
  environments = ["prod", "staging", "dev"]
  zones        = ["a", "b", "c"]
  reserved     = { datacenter = "10.0.0.0/12" }
  # given out by hand: the routable ranges of the two inherited VPCs, from us-east-1's last spare /16
  extra = { "vpc-x-routable" = "10.39.1.0/24", "vpc-y-routable" = "10.39.2.0/24" }
}

output "address_plan" {
  value = module.plan.vpcs
}
TF
cd /root/cloud || exit 1
timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
