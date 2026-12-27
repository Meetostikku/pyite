#!/bin/bash
# Ticket 3: the association meant for cloud.corp.example named the example.com zone, so vpc-data got the split-horizon
# zone (portal's private answer) and not the cloud's names. Point it at the right zone and apply.
cd /root/cloud || exit 1
python3 - <<'PY'
p = "dns.tf"
s = open(p).read()
old = 'resource "aws_route53_zone_association" "cloud_data" {\n  zone_id = aws_route53_zone.example.zone_id'
assert old in s, "the association block is not as expected"
s = s.replace(old, 'resource "aws_route53_zone_association" "cloud_data" {\n  zone_id = aws_route53_zone.cloud.zone_id')
open(p, "w").write(s)
PY
timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
