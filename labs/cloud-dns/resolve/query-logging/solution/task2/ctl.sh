#!/bin/bash
# Task 2: the same configuration logs vpc-data too
cat >> /root/cloud/querylog.tf <<'TF'

# One configuration, a second VPC: vpc-data's queries go to the same log group
resource "aws_route53_resolver_query_log_config_association" "data" {
  resolver_query_log_config_id = aws_route53_resolver_query_log_config.vpc_queries.id
  resource_id                  = aws_vpc.data.id
}
TF
cd /root/cloud && timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
