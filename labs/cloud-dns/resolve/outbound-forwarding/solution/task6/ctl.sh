#!/bin/bash
# Task 6: the override replaces every egress block of dns_out, so it must carry the DNS rules too: UDP and TCP 53
cat > /root/cloud/dns-out_override.tf <<'TF'
# Security review SEC-0412, corrected: the endpoint speaks DNS over port 53 (Do53), so the group keeps UDP and TCP 53;
# the HTTPS rule stays for a later move to DNS over HTTPS
resource "aws_security_group" "dns_out" {
  egress {
    description = "DNS to dcdns, the data center DNS server, UDP"
    from_port   = 53
    to_port     = 53
    protocol    = "udp"
    cidr_blocks = ["192.168.20.53/32"]
  }
  egress {
    description = "DNS to dcdns, the data center DNS server, TCP"
    from_port   = 53
    to_port     = 53
    protocol    = "tcp"
    cidr_blocks = ["192.168.20.53/32"]
  }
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
