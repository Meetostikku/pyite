#!/bin/bash
# Task 1: a private hosted zone with the public zone's name, example.com, associated with vpc-app, and the name
# that must answer differently inside
cat > /root/cloud/split.tf <<'TF'
# Split horizon: the same name as Kestrel Water's public zone, but only vpc-app sees it
resource "aws_route53_zone" "example" {
  name = "example.com"
  vpc {
    vpc_id = aws_vpc.app.id
  }
}

resource "aws_route53_record" "portal" {
  zone_id = aws_route53_zone.example.zone_id
  name    = "portal.example.com"
  type    = "A"
  ttl     = 300
  records = ["10.20.1.10"]
}
TF
cd /root/cloud && timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
