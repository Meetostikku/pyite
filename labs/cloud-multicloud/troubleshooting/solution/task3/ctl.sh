#!/bin/bash
# Ticket 3: the db security group admits TCP 5432 from 10.30.0.0/24 for the meter-analytics service, but azvm is
# 10.30.1.10, in vnet-hub's subnet workload (10.30.1.0/24): no rule admits it. Correct the rule's range in the code
# to the subnet the service runs in (no wider: the rest of vnet-hub has no business with the database) and apply.
cd /root/cloud
sed -i 's#cidr_blocks = \["10\.30\.0\.0/24"\]#cidr_blocks = ["10.30.1.0/24"]#' data.tf
timeout -k 30 300 tofu apply -auto-approve -input=false -no-color
