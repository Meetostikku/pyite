#!/bin/bash
# Task 5: a public NAT gateway in each zone's public subnet, each with an elastic IP address, and a private route
# table per zone whose default route goes to the NAT gateway in the same zone
cat > /root/cloud/egress.tf <<'TF'
# which zone's NAT gateway each zone's private subnet uses; the Runs tab's lever changes it
variable "private_nat" {
  type    = map(string)
  default = { a = "a", b = "b" }
}

resource "aws_eip" "nat" {
  for_each = local.zones
  domain   = "vpc"
  tags     = { Name = "eip-natgw-${each.key}" }
}

resource "aws_nat_gateway" "zone" {
  for_each = local.zones
  timeouts {
    create = "3m"
    delete = "3m"
  }
  allocation_id = aws_eip.nat[each.key].id
  subnet_id     = aws_subnet.public[each.key].id
  tags          = { Name = "natgw-${each.key}" }
  depends_on    = [aws_internet_gateway.prod]
}

resource "aws_route_table" "private" {
  for_each = local.zones
  vpc_id   = aws_vpc.prod.id
  tags     = { Name = "rt-private-${each.key}" }
}

resource "aws_route" "private_default" {
  for_each               = local.zones
  route_table_id         = aws_route_table.private[each.key].id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.zone[var.private_nat[each.key]].id
}

resource "aws_route_table_association" "private" {
  for_each       = local.zones
  subnet_id      = aws_subnet.private[each.key].id
  route_table_id = aws_route_table.private[each.key].id
}

output "nat_public_ips" {
  value = { for k, e in aws_eip.nat : k => e.public_ip }
}
TF
cd /root/cloud && timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
