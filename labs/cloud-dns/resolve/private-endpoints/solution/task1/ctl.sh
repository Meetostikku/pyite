#!/bin/bash
# Task 1: an interface endpoint for the monitoring service in subnet endpoints, with private DNS, and a security
# group that lets the VPC reach it
cat > /root/cloud/endpoints.tf <<'TF'
resource "aws_security_group" "endpoints" {
  name   = "endpoints"
  vpc_id = aws_vpc.app.id
  ingress {
    description = "service port: HTTPS 443 in AWS, plain HTTP 80 on the lab stand-in"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = [aws_vpc.app.cidr_block]
  }
}

# The monitoring service at an address in your subnet; with private DNS its usual name points here, in this VPC
resource "aws_vpc_endpoint" "monitoring" {
  vpc_id              = aws_vpc.app.id
  service_name        = "com.amazonaws.us-east-1.monitoring"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [aws_subnet.endpoints.id]
  security_group_ids  = [aws_security_group.endpoints.id]
  private_dns_enabled = true
  tags                = { Name = "monitoring-if" }
}
TF
cd /root/cloud && timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
