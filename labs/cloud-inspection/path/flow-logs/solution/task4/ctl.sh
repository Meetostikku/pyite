#!/bin/bash
# Task 4: the missing outbound rule: ICMP out of web-a, so the answers to ping leave the subnet. The rule goes inside
# resource "aws_network_acl" "web", before its closing brace (the last line of nacl.tf).
cd /root/cloud
if ! grep -q 'rule_no    = 120' <(sed -n '/egress {/,$p' nacl.tf); then
  sed -i '$d' nacl.tf
  cat >> nacl.tf <<'TF'
  egress {
    rule_no    = 120
    protocol   = "icmp"
    action     = "allow"
    cidr_block = "0.0.0.0/0"
    from_port  = 0
    to_port    = 0
    icmp_type  = -1
    icmp_code  = -1
  }
}
TF
fi
timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
