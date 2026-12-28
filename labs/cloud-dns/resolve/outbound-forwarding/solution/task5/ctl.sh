#!/bin/bash
# Task 5: the security team's change to dns-out, as an override file: one HTTPS rule for DNS over HTTPS
cat > /root/cloud/dns-out_override.tf <<'TF'
# Security review SEC-0412: outbound endpoint traffic encrypted from now on (DNS over HTTPS, TCP 443)
resource "aws_security_group" "dns_out" {
  egress {
    description = "DNS over HTTPS to dcdns, the data center DNS server"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["192.168.20.53/32"]
  }
}
TF
cd /root/cloud && timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
