#!/bin/bash
# Ticket 2: CHG-3095 narrowed the mirror filter's inbound rule to sources in 10.0.0.0/8, so requests from the
# Internet were no longer copied to the sensor; the security team's own tests, from inside, still were. Back to any
# source, in the code.
cd /root/cloud
sed -i 's|source_cidr_block        = "10.0.0.0/8"|source_cidr_block        = "0.0.0.0/0"|' mirror.tf
timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
