#!/bin/bash
# Ticket 1: CHG-3108 sent web-a's default route straight to the internet gateway. Requests from the Internet still
# come in through the gateway route table and the gateway load balancer, so the appliances saw each connection's
# packets from inet but never web1's answers, and dropped the rest of each connection as having no state. Send
# web-a's answers back through the gateway load balancer endpoint, in the code.
cd /root/cloud
sed -i 's|gateway_id = aws_internet_gateway.web.id|vpc_endpoint_id = aws_vpc_endpoint.web.id|' web.tf
timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
