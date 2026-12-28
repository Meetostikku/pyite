#!/bin/bash
# Task 3, the cloud's side: the static route has done its job; remove it, and the VPC-propagated 10.3.0.0/16
# carries the subnet again
rm -f /root/cloud/routes.tf
cd /root/cloud && timeout -k 30 300 tofu apply -no-color -input=false -auto-approve || { echo "tofu apply did not finish in 300 s"; exit 1; }
