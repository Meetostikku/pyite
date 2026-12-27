#!/bin/bash
# Ticket 2: data.tf makes rt-data but never associates it with the subnet data, so the subnet uses the VPC's main
# route table, which has only the local route: db1's replies to the data center and to Azure have nowhere to go.
# Associate rt-data with the subnet in the code and apply.
cd /root/cloud
grep -q 'resource "aws_route_table_association" "data"' data.tf || cat >> data.tf <<'TF'

resource "aws_route_table_association" "data" {
  subnet_id      = aws_subnet.data.id
  route_table_id = aws_route_table.data.id
}
TF
timeout -k 30 300 tofu apply -auto-approve -input=false -no-color
