#!/bin/bash
# Task 2: the private zone answers alone for example.com, so it needs www too, with the public site's address
cat > /root/cloud/split-www.tf <<'TF'
resource "aws_route53_record" "www" {
  zone_id = aws_route53_zone.example.zone_id
  name    = "www.example.com"
  type    = "A"
  ttl     = 300
  records = ["203.0.113.81"]
}
TF
cd /root/cloud && timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
