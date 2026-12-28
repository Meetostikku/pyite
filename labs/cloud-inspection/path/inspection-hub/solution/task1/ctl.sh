#!/bin/bash
# Task 1: a central inspection VPC behind the transit gateway. vpc-insp is attached in both zones (subnets tgw-a
# and tgw-b, each sending everything to its zone's appliance), the appliances' subnets send the rest of 10/8 back
# to the transit gateway, and two transit gateway route tables replace tgw-rt: tgw-spokes (vpc-web and vpc-app,
# everything to vpc-insp) and tgw-insp (vpc-insp, with the spokes' ranges propagated). Appliance mode stays off.
cat > /root/cloud/hub.tf <<'TF'
# Appliance mode on the inspection VPC's attachment: "disable" (AWS's default) or "enable"
variable "appliance_mode" {
  type    = string
  default = "disable"
  validation {
    condition     = contains(["disable", "enable"], var.appliance_mode)
    error_message = "appliance_mode is disable or enable."
  }
}

# One small subnet per zone for the transit gateway's attachment, each routing everything to its zone's appliance
resource "aws_subnet" "tgw_a" {
  vpc_id            = aws_vpc.insp.id
  cidr_block        = "10.50.11.0/24"
  availability_zone = "us-east-1a"
  tags              = { Name = "tgw-a" }
}

resource "aws_subnet" "tgw_b" {
  vpc_id            = aws_vpc.insp.id
  cidr_block        = "10.50.12.0/24"
  availability_zone = "us-east-1b"
  tags              = { Name = "tgw-b" }
}

resource "aws_route_table" "tgw_a" {
  vpc_id = aws_vpc.insp.id
  tags   = { Name = "rt-tgw-a" }
  route {
    cidr_block           = "0.0.0.0/0"
    network_interface_id = aws_network_interface.fw1.id
  }
}

resource "aws_route_table" "tgw_b" {
  vpc_id = aws_vpc.insp.id
  tags   = { Name = "rt-tgw-b" }
  route {
    cidr_block           = "0.0.0.0/0"
    network_interface_id = aws_network_interface.fw2.id
  }
}

resource "aws_route_table_association" "tgw_a" {
  subnet_id      = aws_subnet.tgw_a.id
  route_table_id = aws_route_table.tgw_a.id
}

resource "aws_route_table_association" "tgw_b" {
  subnet_id      = aws_subnet.tgw_b.id
  route_table_id = aws_route_table.tgw_b.id
}

# The appliances' subnets: what an appliance passes on goes back to the transit gateway
resource "aws_route_table" "fw" {
  vpc_id = aws_vpc.insp.id
  tags   = { Name = "rt-fw" }
  route {
    cidr_block         = "10.0.0.0/8"
    transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  }
  # the attachment first, then the route that sends to it
  depends_on = [aws_ec2_transit_gateway_vpc_attachment.insp]
}

resource "aws_route_table_association" "fw_a" {
  subnet_id      = aws_subnet.fw_a.id
  route_table_id = aws_route_table.fw.id
}

resource "aws_route_table_association" "fw_b" {
  subnet_id      = aws_subnet.fw_b.id
  route_table_id = aws_route_table.fw.id
}

# The inspection VPC's attachment, one subnet in each zone
resource "aws_ec2_transit_gateway_vpc_attachment" "insp" {
  transit_gateway_id     = aws_ec2_transit_gateway.tgw.id
  vpc_id                 = aws_vpc.insp.id
  subnet_ids             = [aws_subnet.tgw_a.id, aws_subnet.tgw_b.id]
  appliance_mode_support = var.appliance_mode
  tags                   = { Name = "vpc-insp" }
}

# tgw-spokes: the table the spoke VPCs' traffic is looked up in; everything goes to the inspection VPC
resource "aws_ec2_transit_gateway_route_table" "spokes" {
  transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  tags               = { Name = "tgw-spokes" }
}

resource "aws_ec2_transit_gateway_route" "spokes_default" {
  destination_cidr_block         = "0.0.0.0/0"
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.insp.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.spokes.id
}

# tgw-insp: the table inspected traffic is looked up in; it knows the spokes' ranges
resource "aws_ec2_transit_gateway_route_table" "insp" {
  transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  tags               = { Name = "tgw-insp" }
}

resource "aws_ec2_transit_gateway_route_table_association" "insp" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.insp.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.insp.id
}
TF
cat > /root/cloud/transit.tf <<'TF'
# The transit gateway (AS 64512, its default). vpc-web (zone a) and vpc-app (zone b) are associated with tgw-spokes,
# so their traffic goes to the inspection VPC (hub.tf), and propagate their ranges into tgw-insp, so inspected
# traffic finds its way back to them. tgw-rt, the table they shared before, is gone.
resource "aws_ec2_transit_gateway" "tgw" {
  amazon_side_asn                 = 64512
  default_route_table_association = "disable"
  default_route_table_propagation = "disable"
  tags                            = { Name = "tgw" }
  timeouts {
    create = "3m"
    delete = "3m"
  }
}

resource "aws_ec2_transit_gateway_vpc_attachment" "web" {
  transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  vpc_id             = aws_vpc.web.id
  subnet_ids         = [aws_subnet.web_a.id]
  tags               = { Name = "vpc-web" }
}

resource "aws_ec2_transit_gateway_vpc_attachment" "app" {
  transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  vpc_id             = aws_vpc.app.id
  subnet_ids         = [aws_subnet.app_b.id]
  tags               = { Name = "vpc-app" }
}

resource "aws_ec2_transit_gateway_route_table_association" "web" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.web.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.spokes.id
}

resource "aws_ec2_transit_gateway_route_table_propagation" "web" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.web.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.insp.id
}

resource "aws_ec2_transit_gateway_route_table_association" "app" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.app.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.spokes.id
}

resource "aws_ec2_transit_gateway_route_table_propagation" "app" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.app.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.insp.id
}
TF
cd /root/cloud && timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
