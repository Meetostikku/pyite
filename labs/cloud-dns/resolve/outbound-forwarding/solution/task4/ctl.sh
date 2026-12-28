#!/bin/bash
# Task 4: a system rule keeps cloud.corp.example with the VPC resolver, under the corp.example forwarding rule
cat > /root/cloud/system-rule.tf <<'TF'
# cloud.corp.example is the cloud's own (the private zone): resolve it here, don't forward it
resource "aws_route53_resolver_rule" "cloud" {
  name        = "cloud"
  domain_name = "cloud.corp.example"
  rule_type   = "SYSTEM"
}

resource "aws_route53_resolver_rule_association" "cloud_app" {
  resolver_rule_id = aws_route53_resolver_rule.cloud.id
  vpc_id           = aws_vpc.app.id
}
TF
cd /root/cloud && timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
