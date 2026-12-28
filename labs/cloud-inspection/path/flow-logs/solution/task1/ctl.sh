#!/bin/bash
# Task 1: a CloudWatch Logs group, flow-web, and a flow log on web1's network interface that records all its
# traffic, accepted and rejected, in the default (version 2) format
cat > /root/cloud/flowlogs.tf <<'TF'
# Where the records go: a CloudWatch Logs group
resource "aws_cloudwatch_log_group" "flow_web" {
  name = "flow-web"
}

# A flow log on web1's network interface. AWS writes to the group with an IAM role you allow it to use; the lab's
# cloud checks no permissions, so the role's ARN only has to look like one.
resource "aws_flow_log" "web1" {
  eni_id                   = aws_network_interface.web1.id
  traffic_type             = "ALL"
  log_destination_type     = "cloud-watch-logs"
  log_destination          = aws_cloudwatch_log_group.flow_web.arn
  iam_role_arn             = "arn:aws:iam::123456789012:role/flow-logs"
  max_aggregation_interval = 60
  tags                     = { Name = "flow-web1" }
}
TF
cd /root/cloud && timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
