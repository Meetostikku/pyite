#!/bin/bash
# Task 1: a traffic mirror of web1's network interface to the sensor's: the target (the sensor's interface), a
# filter with one inbound rule (TCP to port 80), and the session that ties web1's interface, the filter and the
# target together, with session number 1 and VXLAN network identifier (VNI) 4242.
cat > /root/cloud/mirror.tf <<'TF'
# Traffic Mirroring: copies of web1's packets, wrapped in VXLAN, to the security team's sensor.
# Where copies go: the sensor's network interface (its security group already allows UDP 4789 from the VPC).
resource "aws_ec2_traffic_mirror_target" "sensor" {
  description          = "the security team's sensor"
  network_interface_id = aws_network_interface.sensor.id
  tags                 = { Name = "sensor" }
}

# What is copied: the filter's rules, lowest number first, the first match decides. No rule, no copy.
resource "aws_ec2_traffic_mirror_filter" "web" {
  description = "web1's web traffic"
  tags        = { Name = "web-http" }
}

resource "aws_ec2_traffic_mirror_filter_rule" "http_in" {
  description              = "requests arriving for port 80"
  traffic_mirror_filter_id = aws_ec2_traffic_mirror_filter.web.id
  traffic_direction        = "ingress"
  rule_number              = 100
  rule_action              = "accept"
  protocol                 = 6
  source_cidr_block        = "0.0.0.0/0"
  destination_cidr_block   = "0.0.0.0/0"
  destination_port_range {
    from_port = 80
    to_port   = 80
  }
}

# From where: web1's network interface, as session 1, labeled VNI 4242
resource "aws_ec2_traffic_mirror_session" "web1" {
  description              = "web1 to the sensor"
  network_interface_id     = aws_network_interface.web1.id
  traffic_mirror_filter_id = aws_ec2_traffic_mirror_filter.web.id
  traffic_mirror_target_id = aws_ec2_traffic_mirror_target.sensor.id
  session_number           = 1
  virtual_network_id       = 4242
  tags                     = { Name = "web1-to-sensor" }
}
TF
cd /root/cloud && timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
