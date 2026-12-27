#!/bin/bash
# Task 2, the AWS side: an outbound endpoint, a forwarding rule for azure.kestrel.internal to Azure's inbound
# endpoint (10.30.3.4), and the rule's association with vpc-app
cat > /root/cloud/dns-out.tf <<'TF'
# Queries for Azure's private zone leave vpc-app from the outbound endpoint, to vnet-hub's inbound endpoint

resource "aws_security_group" "dns_out" {
  name   = "dns-out"
  vpc_id = module.app.vpc_id
  egress {
    from_port   = 53
    to_port     = 53
    protocol    = "udp"
    cidr_blocks = ["10.30.3.4/32"]
  }
  egress {
    from_port   = 53
    to_port     = 53
    protocol    = "tcp"
    cidr_blocks = ["10.30.3.4/32"]
  }
}

resource "aws_route53_resolver_endpoint" "out" {
  timeouts {
    create = "3m"
    delete = "3m"
  }
  name               = "out-azure"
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

resource "aws_route53_resolver_rule" "azure" {
  name                 = "azure"
  domain_name          = "azure.kestrel.internal"
  rule_type            = "FORWARD"
  resolver_endpoint_id = aws_route53_resolver_endpoint.out.id
  target_ip {
    ip = "10.30.3.4"
  }
}

resource "aws_route53_resolver_rule_association" "azure" {
  resolver_rule_id = aws_route53_resolver_rule.azure.id
  vpc_id           = module.app.vpc_id
}
TF
cd /root/cloud && timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
