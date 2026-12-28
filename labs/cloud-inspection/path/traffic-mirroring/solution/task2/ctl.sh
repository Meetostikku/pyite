#!/bin/bash
# Task 2: an outbound rule in the same filter, so web1's answers (TCP from port 80) are copied too. In a file of
# its own, mirror-out.tf, so running the script again rewrites it.
cat > /root/cloud/mirror-out.tf <<'TF'

resource "aws_ec2_traffic_mirror_filter_rule" "http_out" {
  description              = "web1's answers from port 80"
  traffic_mirror_filter_id = aws_ec2_traffic_mirror_filter.web.id
  traffic_direction        = "egress"
  rule_number              = 100
  rule_action              = "accept"
  protocol                 = 6
  source_cidr_block        = "0.0.0.0/0"
  destination_cidr_block   = "0.0.0.0/0"
  source_port_range {
    from_port = 80
    to_port   = 80
  }
}
TF
cd /root/cloud && timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
