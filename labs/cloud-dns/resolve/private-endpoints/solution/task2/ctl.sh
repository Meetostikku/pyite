#!/bin/bash
# Task 2: a gateway endpoint for the object store (S3), on the route table app's subnet uses
cat > /root/cloud/endpoints-s3.tf <<'TF'
# No address and no DNS change: a route in rt-app to the object store's prefix list, through the endpoint
resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.app.id
  service_name      = "com.amazonaws.us-east-1.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [aws_route_table.app.id]
  tags              = { Name = "s3-gw" }
}
TF
cd /root/cloud && timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
