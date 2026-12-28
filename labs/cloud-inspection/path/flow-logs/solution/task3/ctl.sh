#!/bin/bash
# Task 3: the network ACL the auditors asked for on subnet web-a, as the change request wrote it: web pages and ping
# in, answers to web clients and calls to vpc-app out. It has no outbound rule for ICMP.
cat > /root/cloud/nacl.tf <<'TF'
resource "aws_network_acl" "web" {
  vpc_id     = aws_vpc.web.id
  subnet_ids = [aws_subnet.web_a.id]
  tags       = { Name = "nacl-web" }

  # inbound: web pages from anywhere, ping from anywhere, answers to web1's own requests
  ingress {
    rule_no    = 100
    protocol   = "tcp"
    action     = "allow"
    cidr_block = "0.0.0.0/0"
    from_port  = 80
    to_port    = 80
  }
  ingress {
    rule_no    = 110
    protocol   = "icmp"
    action     = "allow"
    cidr_block = "0.0.0.0/0"
    from_port  = 0
    to_port    = 0
    icmp_type  = -1
    icmp_code  = -1
  }
  ingress {
    rule_no    = 120
    protocol   = "tcp"
    action     = "allow"
    cidr_block = "0.0.0.0/0"
    from_port  = 1024
    to_port    = 65535
  }

  # outbound: answers to web clients (their ephemeral ports), and web1's calls to vpc-app
  egress {
    rule_no    = 100
    protocol   = "tcp"
    action     = "allow"
    cidr_block = "0.0.0.0/0"
    from_port  = 1024
    to_port    = 65535
  }
  egress {
    rule_no    = 110
    protocol   = "tcp"
    action     = "allow"
    cidr_block = "10.40.0.0/16"
    from_port  = 80
    to_port    = 80
  }
}
TF
cd /root/cloud && timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
