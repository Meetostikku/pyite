#!/bin/bash
# Task 1: a private hosted zone cloud.corp.example, associated with vpc-app, and its first record
cat > /root/cloud/dns.tf <<'TF'
# A private hosted zone: the vpc block makes it private and associates it with vpc-app. vpc-data is added by an
# aws_route53_zone_association (Task 2), so OpenTofu must not undo that on the next apply.
resource "aws_route53_zone" "cloud" {
  name = "cloud.corp.example"
  vpc {
    vpc_id = aws_vpc.app.id
  }
  lifecycle {
    ignore_changes = [vpc]
  }
}

resource "aws_route53_record" "api" {
  zone_id = aws_route53_zone.cloud.zone_id
  name    = "api.cloud.corp.example"
  type    = "A"
  ttl     = 300
  records = ["10.20.1.10"]
}
TF
cd /root/cloud && timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
