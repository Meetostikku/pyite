#!/bin/bash
# Task 1: the appliance's place in vpc-web. Subnet inspect-a (zone us-east-1a) with its own route table,
# rt-inspect, whose default route is the internet gateway; a security group that lets everything through (the
# appliance's own rules decide); and fw1's second network interface, 10.30.8.10, with source/destination
# checking off so it may forward traffic that isn't its own.
cat > /root/cloud/ingress.tf <<'TF'
# Ingress routing: fw1 inspects what the Internet sends to subnet web-a, before web1 gets it.
resource "aws_subnet" "inspect_a" {
  vpc_id            = aws_vpc.web.id
  cidr_block        = "10.30.8.0/24"
  availability_zone = "us-east-1a"
  tags              = { Name = "inspect-a" }
}

# What fw1 sends on: to the Internet by the internet gateway, to the VPC by the local route
resource "aws_route_table" "inspect" {
  vpc_id = aws_vpc.web.id
  tags   = { Name = "rt-inspect" }
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.web.id
  }
}

resource "aws_route_table_association" "inspect_a" {
  subnet_id      = aws_subnet.inspect_a.id
  route_table_id = aws_route_table.inspect.id
}

resource "aws_security_group" "appliance_web" {
  name   = "appliance-web"
  vpc_id = aws_vpc.web.id
  ingress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# fw1's second network interface, in vpc-web (its first is in vpc-insp): eth2 on the fw1 node
resource "aws_network_interface" "fw1_web" {
  subnet_id         = aws_subnet.inspect_a.id
  private_ips       = ["10.30.8.10"]
  security_groups   = [aws_security_group.appliance_web.id]
  source_dest_check = false
  tags              = { Name = "fw1-web", "pyite:node" = "fw1" }
}
TF
cd /root/cloud && timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
