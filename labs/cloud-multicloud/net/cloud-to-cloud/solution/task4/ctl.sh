#!/bin/bash
# Task 4: vpc-app's route table sends vnet-hub's range to the transit gateway, and app1's security group lets
# the Azure virtual network in (ping and the web service)
cd /root/cloud
python3 - <<'PY'
p = "network.tf"
s = open(p).read()
route = '''  route {
    cidr_block         = "10.30.0.0/16"
    transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  }
'''
if '"10.30.0.0/16"' not in s.split('resource "aws_route_table"')[1]:
    s = s.replace('  tags   = { Name = "rt-app" }\n', '  tags   = { Name = "rt-app" }\n' + route, 1)
rules = '''  ingress {
    description = "ping from the Azure vnet-hub"
    from_port   = -1
    to_port     = -1
    protocol    = "icmp"
    cidr_blocks = ["10.30.0.0/16"]
  }
  ingress {
    description = "the web service from the Azure vnet-hub"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["10.30.0.0/16"]
  }
'''
if "the Azure vnet-hub" not in s:
    s = s.replace('  egress {\n    from_port   = 0', rules + '  egress {\n    from_port   = 0', 1)
open(p, "w").write(s)
PY
timeout -k 30 300 tofu apply -auto-approve -input=false -no-color
