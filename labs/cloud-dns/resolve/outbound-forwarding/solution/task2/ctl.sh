#!/bin/bash
# Task 2: an outbound endpoint with an address in each zone's subnet, a security group that lets it send DNS to the
# data center, a forwarding rule for corp.example and the rule's association with vpc-app
cat > /root/cloud/resolver.tf <<'TF'
# The outbound endpoint's security group: DNS out to the data center's server, over UDP and TCP
resource "aws_security_group" "dns_out" {
  name   = "dns-out"
  vpc_id = aws_vpc.app.id
  egress {
    from_port   = 53
    to_port     = 53
    protocol    = "udp"
    cidr_blocks = ["192.168.20.53/32"]
  }
  egress {
    from_port   = 53
    to_port     = 53
    protocol    = "tcp"
    cidr_blocks = ["192.168.20.53/32"]
  }
}

# Queries the VPC resolver forwards leave from these two addresses, one per availability zone
resource "aws_route53_resolver_endpoint" "out" {
  timeouts {
    create = "3m"
    delete = "3m"
  }
  name               = "out-app"
  direction          = "OUTBOUND"
  security_group_ids = [aws_security_group.dns_out.id]
  ip_address {
    subnet_id = aws_subnet.res_a.id
    ip        = "10.20.2.20"
  }
  ip_address {
    subnet_id = aws_subnet.res_b.id
    ip        = "10.20.3.20"
  }
}

# corp.example and every name under it go to the data center's server
resource "aws_route53_resolver_rule" "corp" {
  name                 = "corp"
  domain_name          = "corp.example"
  rule_type            = "FORWARD"
  resolver_endpoint_id = aws_route53_resolver_endpoint.out.id
  target_ip {
    ip = "192.168.20.53"
  }
}

resource "aws_route53_resolver_rule_association" "corp_app" {
  resolver_rule_id = aws_route53_resolver_rule.corp.id
  vpc_id           = aws_vpc.app.id
}
TF
cd /root/cloud && timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
