#!/bin/bash
# Task 4: a network ACL for the two private subnets. The egress-only internet gateway can't have a security group,
# so the subnet edge decides what may use it: inside the cloud block anything, out to the IPv6 Internet only HTTP
# and HTTPS, and in from it only the replies (stateless: the ephemeral ports, 1024-65535 as AWS suggests).
cat > /root/cloud/nacl.tf <<'TF'
resource "aws_network_acl" "private" {
  vpc_id     = aws_vpc.prod.id
  subnet_ids = [for s in aws_subnet.private : s.id]
  tags       = { Name = "acl-private" }
}

locals {
  prod_v6 = aws_vpc.prod.ipv6_cidr_block
  # inbound (egress = false) and outbound rules; "-1" is every protocol. 10.32.0.0/12 is the address plan's cloud
  # block: vpc-prod with the load balancer, and the inherited VPCs' routable ranges 10.39.1.0/24 and 10.39.2.0/24.
  # "58" is ICMPv6, and icmp its type: 2 is Packet Too Big, which IPv6 Path MTU Discovery needs (RFC 4890 4.3.1)
  acl_private = {
    in-100  = { rule = 100, egress = false, protocol = "-1", from = 0, to = 0, v4 = "10.32.0.0/12", v6 = null, icmp = null }
    in-105  = { rule = 105, egress = false, protocol = "-1", from = 0, to = 0, v4 = null, v6 = local.prod_v6, icmp = null }
    in-115  = { rule = 115, egress = false, protocol = "58", from = 0, to = 0, v4 = null, v6 = "::/0", icmp = 2 }
    in-120  = { rule = 120, egress = false, protocol = "tcp", from = 1024, to = 65535, v4 = null, v6 = "::/0", icmp = null }
    out-100 = { rule = 100, egress = true, protocol = "-1", from = 0, to = 0, v4 = "10.32.0.0/12", v6 = null, icmp = null }
    out-105 = { rule = 105, egress = true, protocol = "-1", from = 0, to = 0, v4 = null, v6 = local.prod_v6, icmp = null }
    out-120 = { rule = 120, egress = true, protocol = "tcp", from = 80, to = 80, v4 = null, v6 = "::/0", icmp = null }
    out-125 = { rule = 125, egress = true, protocol = "tcp", from = 443, to = 443, v4 = null, v6 = "::/0", icmp = null }
  }
}

resource "aws_network_acl_rule" "private" {
  for_each        = local.acl_private
  network_acl_id  = aws_network_acl.private.id
  rule_number     = each.value.rule
  egress          = each.value.egress
  protocol        = each.value.protocol
  rule_action     = "allow"
  from_port       = each.value.from
  to_port         = each.value.to
  cidr_block      = each.value.v4
  ipv6_cidr_block = each.value.v6
  icmp_type       = each.value.icmp
  icmp_code       = each.value.icmp == null ? null : -1
}
TF
cd /root/cloud || exit 1
timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
