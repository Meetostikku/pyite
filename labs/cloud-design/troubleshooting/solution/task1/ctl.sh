#!/bin/bash
# Ticket 1: b-public lost its explicit association with rt-public in the console, so it fell back to vpc-prod's main
# route table, which has no IPv4 default route: the load balancer's zone b port could take requests from the Internet
# but not send its answers back. The code still has the association: a plan shows it as one to create, and an
# apply puts it back.
cd /root/cloud || exit 1
timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
