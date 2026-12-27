#!/bin/bash
# Task 5: a second flow log on web1's network interface, to its own log group, in a custom format: the version 3
# and 5 fields (tcp-flags, flow-direction, traffic-path, pkt-srcaddr, pkt-dstaddr) beside the addresses
cat > /root/cloud/flowlogs-v5.tf <<'TF'
resource "aws_cloudwatch_log_group" "flow_web_v5" {
  name = "flow-web-v5"
}

# $${...} is a literal ${...} in HCL: AWS wants the field names in that form
resource "aws_flow_log" "web1_v5" {
  eni_id                   = aws_network_interface.web1.id
  traffic_type             = "ALL"
  log_destination_type     = "cloud-watch-logs"
  log_destination          = aws_cloudwatch_log_group.flow_web_v5.arn
  iam_role_arn             = "arn:aws:iam::123456789012:role/flow-logs"
  max_aggregation_interval = 60
  log_format               = "$${version} $${interface-id} $${flow-direction} $${srcaddr} $${dstaddr} $${pkt-srcaddr} $${pkt-dstaddr} $${dstport} $${protocol} $${tcp-flags} $${traffic-path} $${action}"
  tags                     = { Name = "flow-web1-v5" }
}
TF
cd /root/cloud && timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
