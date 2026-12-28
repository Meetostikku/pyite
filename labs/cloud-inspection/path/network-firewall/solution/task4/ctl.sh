#!/bin/bash
# Task 4: a second log group and a flow log on fw1's network interface, in a custom format with the version 3
# and 5 fields that tell the interface's own address from the packet's
cat > /root/cloud/fwflow.tf <<'TF'
resource "aws_cloudwatch_log_group" "flow_fw1" {
  name = "flow-fw1"
}

# $${...} is a literal ${...} in HCL: AWS wants the field names in that form
resource "aws_flow_log" "fw1" {
  eni_id                   = aws_network_interface.fw1.id
  traffic_type             = "ALL"
  log_destination_type     = "cloud-watch-logs"
  log_destination          = aws_cloudwatch_log_group.flow_fw1.arn
  iam_role_arn             = "arn:aws:iam::123456789012:role/flow-logs"
  max_aggregation_interval = 60
  log_format               = "$${version} $${interface-id} $${flow-direction} $${srcaddr} $${pkt-srcaddr} $${dstaddr} $${pkt-dstaddr} $${dstport} $${protocol} $${tcp-flags} $${traffic-path} $${action}"
  tags                     = { Name = "flow-fw1" }
}
TF
cd /root/cloud && timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
