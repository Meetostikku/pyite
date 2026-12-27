#!/bin/bash
# Task 4: a system rule keeps billing.corp.example with the VPC resolver, as Part 4 of outbound-forwarding did for
# cloud.corp.example
cat >> /root/cloud/billing.tf <<'TF'

# billing.corp.example is the cloud's own: resolve it here, don't forward it with corp.example
resource "aws_route53_resolver_rule" "billing" {
  name        = "billing"
  domain_name = "billing.corp.example"
  rule_type   = "SYSTEM"
}

resource "aws_route53_resolver_rule_association" "billing_app" {
  resolver_rule_id = aws_route53_resolver_rule.billing.id
  vpc_id           = aws_vpc.app.id
}
TF
cd /root/cloud && timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
