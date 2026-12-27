#!/bin/bash
# Task 3: the source address inet sees for prod1 and dev1 is the NAT gateway's elastic IP address
mkdir -p /root/answers
cd /root/cloud && tofu output -raw egress_public_ip > /root/answers/egress-source
cat /root/answers/egress-source; echo
