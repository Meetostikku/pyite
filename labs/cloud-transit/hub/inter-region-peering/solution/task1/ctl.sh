#!/bin/bash
# Task 1: the second Region, us-west-2. A second provider (alias west, written by lab-provider), its own transit gateway tgw-west
# (AS 64513) with one route table, and vpc-west with west1's network interface, attached and propagating.
# the provider for Region 2: the same block as providers.tf's, from the same helper, with alias west
lab-provider us-west-2 west > /root/cloud/west-provider.tf
cat > /root/cloud/west.tf <<'TF'
# Region 2's resources: every one with provider = aws.west lives in us-west-2.
resource "aws_ec2_transit_gateway" "west" {
  provider                        = aws.west
  amazon_side_asn                 = 64513
  default_route_table_association = "disable"
  default_route_table_propagation = "disable"
  tags                            = { Name = "tgw-west" }
}

resource "aws_ec2_transit_gateway_route_table" "west" {
  provider           = aws.west
  transit_gateway_id = aws_ec2_transit_gateway.west.id
  tags               = { Name = "tgw-west-rt" }
}

resource "aws_vpc" "west" {
  provider   = aws.west
  cidr_block = "10.5.0.0/16"
  tags       = { Name = "vpc-west" }
}

resource "aws_subnet" "west" {
  provider   = aws.west
  vpc_id     = aws_vpc.west.id
  cidr_block = "10.5.1.0/24"
  tags       = { Name = "west" }
}

resource "aws_security_group" "west" {
  provider = aws.west
  name     = "vm-west"
  vpc_id   = aws_vpc.west.id
  ingress {
    from_port   = -1
    to_port     = -1
    protocol    = "icmp"
    cidr_blocks = ["10.0.0.0/8"]
  }
  ingress {
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["10.0.0.0/8"]
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_network_interface" "west1" {
  provider        = aws.west
  subnet_id       = aws_subnet.west.id
  private_ips     = ["10.5.1.10"]
  security_groups = [aws_security_group.west.id]
  tags            = { Name = "west1", "pyite:node" = "west1" }
}

resource "aws_ec2_transit_gateway_vpc_attachment" "west" {
  provider           = aws.west
  transit_gateway_id = aws_ec2_transit_gateway.west.id
  vpc_id             = aws_vpc.west.id
  subnet_ids         = [aws_subnet.west.id]
  tags               = { Name = "vpc-west" }
}

resource "aws_ec2_transit_gateway_route_table_association" "west" {
  provider                       = aws.west
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.west.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.west.id
}

resource "aws_ec2_transit_gateway_route_table_propagation" "west" {
  provider                       = aws.west
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.west.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.west.id
}

# west's subnet: the company's other ranges go to this Region's transit gateway
resource "aws_route_table" "west" {
  provider = aws.west
  vpc_id   = aws_vpc.west.id
  tags     = { Name = "rt-west" }
  route {
    cidr_block         = "10.0.0.0/8"
    transit_gateway_id = aws_ec2_transit_gateway.west.id
  }
  depends_on = [aws_ec2_transit_gateway_vpc_attachment.west]
}

resource "aws_route_table_association" "west" {
  provider       = aws.west
  subnet_id      = aws_subnet.west.id
  route_table_id = aws_route_table.west.id
}
TF
cd /root/cloud && timeout -k 30 300 tofu apply -no-color -input=false -auto-approve || { echo "tofu apply did not finish in 300 s"; exit 1; }
