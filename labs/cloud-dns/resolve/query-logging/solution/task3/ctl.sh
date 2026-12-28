#!/bin/bash
# Task 3: the billing team's change: a private hosted zone billing.corp.example for vpc-app, with its API's name
cat > /root/cloud/billing.tf <<'TF'
# The billing team's private zone, associated with vpc-app, and the name its application calls
resource "aws_route53_zone" "billing" {
  name = "billing.corp.example"
  vpc {
    vpc_id = aws_vpc.app.id
  }
}

resource "aws_route53_record" "billing_api" {
  zone_id = aws_route53_zone.billing.zone_id
  name    = "api.billing.corp.example"
  type    = "A"
  ttl     = 300
  records = ["10.20.1.10"]
}
TF
cd /root/cloud && timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
