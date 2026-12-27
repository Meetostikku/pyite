#!/bin/bash
# Task 1, the AWS side: DNS on in the spoke module (both VPC attributes), a private hosted zone aws.kestrel.internal
# for vpc-app, two subnets for the Resolver's endpoints with a route table that reaches vnet-hub through the transit
# gateway, and an inbound endpoint whose security group lets in Azure's outbound endpoint's subnet, 10.30.2.0/24
cd /root/cloud || exit 1
grep -q enable_dns_hostnames modules/spoke-vpc/main.tf || sed -i 's/^  cidr_block = var.cidr$/  cidr_block           = var.cidr\n  enable_dns_support   = true\n  enable_dns_hostnames = true/' modules/spoke-vpc/main.tf
cat > /root/cloud/dns.tf <<'TF'
# Route 53 for vpc-app: a private zone, and the Resolver's inbound endpoint that vnet-hub's resolver forwards to

resource "aws_route53_zone" "aws" {
  name = "aws.kestrel.internal"
  vpc {
    vpc_id = module.app.vpc_id
  }
}

resource "aws_route53_record" "app1" {
  zone_id = aws_route53_zone.aws.zone_id
  name    = "app1.aws.kestrel.internal"
  type    = "A"
  ttl     = 60
  records = ["10.20.1.10"]
}

# Two subnets for the endpoints' addresses, one per availability zone, and their route table: vnet-hub's range
# goes to the transit gateway, so the endpoints' answers find their way back
resource "aws_subnet" "res_a" {
  vpc_id            = module.app.vpc_id
  cidr_block        = "10.20.2.0/24"
  availability_zone = "us-east-1a"
  tags              = { Name = "res-a" }
}

resource "aws_subnet" "res_b" {
  vpc_id            = module.app.vpc_id
  cidr_block        = "10.20.3.0/24"
  availability_zone = "us-east-1b"
  tags              = { Name = "res-b" }
}

resource "aws_route_table" "res" {
  vpc_id = module.app.vpc_id
  tags   = { Name = "rt-res" }
  route {
    cidr_block         = "10.30.0.0/16"
    transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  }
}

resource "aws_route_table_association" "res_a" {
  subnet_id      = aws_subnet.res_a.id
  route_table_id = aws_route_table.res.id
}

resource "aws_route_table_association" "res_b" {
  subnet_id      = aws_subnet.res_b.id
  route_table_id = aws_route_table.res.id
}

# Only Azure's outbound endpoint may ask, over UDP and TCP port 53: its subnet dns-outbound, which no other
# resource may use (Azure shows no fixed source address for an outbound endpoint)
resource "aws_security_group" "dns_in" {
  name   = "dns-in"
  vpc_id = module.app.vpc_id
  ingress {
    from_port   = 53
    to_port     = 53
    protocol    = "udp"
    cidr_blocks = ["10.30.2.0/24"]
  }
  ingress {
    from_port   = 53
    to_port     = 53
    protocol    = "tcp"
    cidr_blocks = ["10.30.2.0/24"]
  }
}

resource "aws_route53_resolver_endpoint" "in" {
  timeouts {
    create = "3m"
    delete = "3m"
  }
  name               = "in-azure"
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
timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
