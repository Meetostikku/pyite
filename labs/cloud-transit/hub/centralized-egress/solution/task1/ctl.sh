#!/bin/bash
# Task 1: the egress VPC's way out. An internet gateway, an elastic IP address and a public NAT gateway in
# egress-public; the attachment subnet's table sends everything to the NAT gateway, the public subnet's table sends
# the Internet to the internet gateway and the company's ranges back to the transit gateway.
cat > /root/cloud/egress.tf <<'TF'
resource "aws_internet_gateway" "egress" {
  vpc_id = aws_vpc.egress.id
  tags   = { Name = "igw-egress" }
}

# the public address the Internet will see for every spoke
resource "aws_eip" "natgw" {
  domain = "vpc"
  tags   = { Name = "eip-natgw-egress" }
}

resource "aws_nat_gateway" "egress" {
  timeouts {
    create = "3m"
    delete = "3m"
  }
  connectivity_type = "public"
  allocation_id     = aws_eip.natgw.id
  subnet_id         = aws_subnet.egress_public.id
  tags              = { Name = "natgw-egress" }
  depends_on        = [aws_internet_gateway.egress]
}

# where the transit gateway's traffic lands in vpc-egress: everything to the NAT gateway
resource "aws_route_table" "egress_tgw" {
  vpc_id = aws_vpc.egress.id
  tags   = { Name = "rt-egress-tgw" }
  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.egress.id
  }
}

resource "aws_route_table_association" "egress_tgw" {
  subnet_id      = aws_subnet.egress_tgw.id
  route_table_id = aws_route_table.egress_tgw.id
}

# the NAT gateway's subnet: the Internet through the internet gateway, the replies to the spokes back to the hub
resource "aws_route_table" "egress_public" {
  vpc_id = aws_vpc.egress.id
  tags   = { Name = "rt-egress-pub" }
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.egress.id
  }
  route {
    cidr_block         = "10.0.0.0/8"
    transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  }
}

resource "aws_route_table_association" "egress_public" {
  subnet_id      = aws_subnet.egress_public.id
  route_table_id = aws_route_table.egress_public.id
}

output "egress_public_ip" {
  value = aws_eip.natgw.public_ip
}
TF
cd /root/cloud && timeout -k 30 300 tofu apply -no-color -input=false -auto-approve || { echo "tofu apply did not finish in 300 s"; exit 1; }
