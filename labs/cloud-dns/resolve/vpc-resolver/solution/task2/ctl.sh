#!/bin/bash
# Task 2: DNS hostnames on for vpc-data, and the zone associated with it too
cd /root/cloud
python3 - <<'PY'
import re
p = "network.tf"
s = open(p).read()
s = re.sub(r'(cidr_block           = "10\.30\.0\.0/16"\n  enable_dns_support   = true\n  enable_dns_hostnames = )false', r'\1true', s)
open(p, "w").write(s)
PY
cat > dns-data.tf <<'TF'

# vpc-data joins the zone: its VMs now get the private answers too
resource "aws_route53_zone_association" "cloud_data" {
  zone_id = aws_route53_zone.cloud.zone_id
  vpc_id  = aws_vpc.data.id
}
TF
timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
