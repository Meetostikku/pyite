#!/bin/bash
# Task 1: an inbound endpoint with an address in each zone's subnet, and a security group that lets the data
# center's DNS server ask it over UDP and TCP
cat > /root/cloud/inbound.tf <<'TF'
resource "aws_security_group" "dns_in" {
  name   = "dns-in"
  vpc_id = aws_vpc.app.id
  ingress {
    from_port   = 53
    to_port     = 53
    protocol    = "udp"
    cidr_blocks = ["192.168.20.53/32"]
  }
  ingress {
    from_port   = 53
    to_port     = 53
    protocol    = "tcp"
    cidr_blocks = ["192.168.20.53/32"]
  }
}

# The data center's server forwards cloud names to these two addresses, one per availability zone
resource "aws_route53_resolver_endpoint" "in" {
  timeouts {
    create = "3m"
    delete = "3m"
  }
  name               = "in-app"
  direction          = "INBOUND"
  security_group_ids = [aws_security_group.dns_in.id]
  ip_address {
    subnet_id = aws_subnet.res_a.id
    ip        = "10.20.2.10"
  }
  ip_address {
    subnet_id = aws_subnet.res_b.id
    ip        = "10.20.3.10"
  }
}
TF
cd /root/cloud && timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
