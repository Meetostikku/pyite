#!/bin/sh
# Task 1: the meter-data platform's range, 10.21.0.0/16, as a second CIDR block of vpc-app. The VPC's attachment
# propagates every CIDR block of the VPC into tgw-rt, so the transit gateway learns it at once.
cd /root/cloud
cat > meters.tf <<'TF'
# A second address range for vpc-app: the meter-data platform's
resource "aws_vpc_ipv4_cidr_block_association" "meters" {
  vpc_id     = aws_vpc.app.id
  cidr_block = "10.21.0.0/16"
}
TF
tofu apply -auto-approve -input=false -no-color
