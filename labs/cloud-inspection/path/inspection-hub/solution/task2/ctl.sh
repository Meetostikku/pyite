#!/bin/bash
# Task 2: a CloudWatch Logs group, flow-tgw, and a flow log on the transit gateway in AWS's default transit gateway
# format (no log_format: every version 2 to 6 field), with the one aggregation interval a transit gateway allows
cat > /root/cloud/tgw-flowlogs.tf <<'TF'
resource "aws_cloudwatch_log_group" "flow_tgw" {
  name = "flow-tgw"
}

resource "aws_flow_log" "tgw" {
  transit_gateway_id       = aws_ec2_transit_gateway.tgw.id
  log_destination_type     = "cloud-watch-logs"
  log_destination          = aws_cloudwatch_log_group.flow_tgw.arn
  iam_role_arn             = "arn:aws:iam::123456789012:role/flow-logs"
  max_aggregation_interval = 60
  tags                     = { Name = "flow-tgw" }
}
TF
cd /root/cloud && timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
