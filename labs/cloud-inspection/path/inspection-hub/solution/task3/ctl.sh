#!/bin/bash
# Task 3: appliance mode on, on the inspection VPC's attachment. terraform.tfvars is read by every tofu apply, so
# the setting stays.
echo 'appliance_mode = "enable"' > /root/cloud/terraform.tfvars
cd /root/cloud && timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
