#!/bin/bash
# Task 1: a CloudWatch Logs group, a Resolver query logging configuration that writes to it, and its association
# with vpc-app
cat > /root/cloud/querylog.tf <<'TF'
# Where the records go: a CloudWatch Logs group
resource "aws_cloudwatch_log_group" "resolver_queries" {
  name = "resolver-queries"
}

# The query logging configuration: a name and a destination, nothing about which VPCs
resource "aws_route53_resolver_query_log_config" "vpc_queries" {
  name            = "vpc-queries"
  destination_arn = aws_cloudwatch_log_group.resolver_queries.arn
}

# vpc-app's resolver logs every query it answers to that configuration
resource "aws_route53_resolver_query_log_config_association" "app" {
  resolver_query_log_config_id = aws_route53_resolver_query_log_config.vpc_queries.id
  resource_id                  = aws_vpc.app.id
}
TF
cd /root/cloud && timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
