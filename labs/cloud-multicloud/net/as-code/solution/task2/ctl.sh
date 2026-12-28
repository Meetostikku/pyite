#!/bin/bash
# Task 2: the VPC and what lives in it as a module, modules/spoke-vpc, called once for this environment; moved
# blocks tell OpenTofu the resources only changed address, so nothing is destroyed or created
mkdir -p /root/cloud/modules/spoke-vpc
cat > /root/cloud/modules/spoke-vpc/main.tf <<'TF'
# A spoke VPC with one subnet, one VM's network interface and its security group, and a route table that sends
# every peer range to the transit gateway
resource "aws_vpc" "this" {
  cidr_block = var.cidr
  tags       = { Name = var.name }
}

resource "aws_subnet" "this" {
  vpc_id     = aws_vpc.this.id
  cidr_block = var.subnet_cidr
  tags       = { Name = var.subnet_name }
}

resource "aws_security_group" "vm" {
  name   = var.subnet_name
  vpc_id = aws_vpc.this.id
  dynamic "ingress" {
    for_each = var.peers
    content {
      description = "ping from ${ingress.key}"
      from_port   = -1
      to_port     = -1
      protocol    = "icmp"
      cidr_blocks = [ingress.value]
    }
  }
  dynamic "ingress" {
    for_each = var.peers
    content {
      description = "the web service from ${ingress.key}"
      from_port   = 80
      to_port     = 80
      protocol    = "tcp"
      cidr_blocks = [ingress.value]
    }
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_network_interface" "vm" {
  subnet_id       = aws_subnet.this.id
  private_ips     = [var.vm_ip]
  security_groups = [aws_security_group.vm.id]
  tags            = { Name = var.vm_node, "pyite:node" = var.vm_node }
}

resource "aws_route_table" "this" {
  vpc_id = aws_vpc.this.id
  tags   = { Name = "rt-${var.subnet_name}" }
  dynamic "route" {
    for_each = var.peers
    content {
      cidr_block         = route.value
      transit_gateway_id = var.transit_gateway_id
    }
  }
}

resource "aws_route_table_association" "this" {
  subnet_id      = aws_subnet.this.id
  route_table_id = aws_route_table.this.id
}
TF
cat > /root/cloud/modules/spoke-vpc/variables.tf <<'TF'
variable "name" { type = string }                 # the VPC's Name tag
variable "cidr" { type = string }
variable "subnet_name" { type = string }          # the subnet's Name tag, the security group's name
variable "subnet_cidr" { type = string }
variable "vm_node" { type = string }              # the lab node that plays the VM (tag pyite:node)
variable "vm_ip" { type = string }
variable "transit_gateway_id" {                 # null: an environment with no transit gateway (no peers)
  type    = string
  default = null
}
variable "peers" { type = map(string) }           # who may reach the VM, and is routed to the transit gateway
TF
cat > /root/cloud/modules/spoke-vpc/outputs.tf <<'TF'
output "vpc_id" { value = aws_vpc.this.id }
output "subnet_id" { value = aws_subnet.this.id }
TF
cat > /root/cloud/network.tf <<'TF'
# vpc-app, this environment's one spoke VPC, from the module
module "app" {
  source             = "./modules/spoke-vpc"
  name               = "vpc-app"
  cidr               = "10.20.0.0/16"
  subnet_name        = "app"
  subnet_cidr        = "10.20.1.0/24"
  vm_node            = "app1"
  vm_ip              = "10.20.1.10"
  transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  peers = {
    "the data center"  = "192.168.0.0/16"
    "the Azure vnet-hub" = "10.30.0.0/16"
  }
}

# The same resources as before, at their new addresses: OpenTofu moves them in its state instead of replacing them
moved {
  from = aws_vpc.app
  to   = module.app.aws_vpc.this
}
moved {
  from = aws_subnet.app
  to   = module.app.aws_subnet.this
}
moved {
  from = aws_security_group.app
  to   = module.app.aws_security_group.vm
}
moved {
  from = aws_network_interface.app1
  to   = module.app.aws_network_interface.vm
}
moved {
  from = aws_route_table.app
  to   = module.app.aws_route_table.this
}
moved {
  from = aws_route_table_association.app
  to   = module.app.aws_route_table_association.this
}
TF
sed -i 's/aws_vpc\.app\.id/module.app.vpc_id/; s/\[aws_subnet\.app\.id\]/[module.app.subnet_id]/' /root/cloud/transit.tf
cd /root/cloud && timeout -k 30 120 tofu init -input=false -no-color >/dev/null && timeout -k 30 300 tofu apply -auto-approve -input=false -no-color
