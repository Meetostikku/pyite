#!/bin/bash
# Task 2: a gateway route table, rt-edge, associated with the internet gateway itself (an edge association):
# what arrives from the Internet for web-a (10.30.1.0/24) goes to fw1's interface first. In a file of its own, edge.tf.
cat > /root/cloud/edge.tf <<'TF'

# The gateway route table: looked up for traffic entering the VPC through the internet gateway
resource "aws_route_table" "edge" {
  vpc_id = aws_vpc.web.id
  tags   = { Name = "rt-edge" }
  route {
    cidr_block           = "10.30.1.0/24"
    network_interface_id = aws_network_interface.fw1_web.id
  }
}

resource "aws_route_table_association" "edge" {
  gateway_id     = aws_internet_gateway.web.id
  route_table_id = aws_route_table.edge.id
}
TF
cd /root/cloud && timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
