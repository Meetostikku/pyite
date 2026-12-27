#!/bin/bash
# Task 1: a gateway load balancer in front of fw1 and fw2, reached from vpc-web through a gateway load balancer
# endpoint; the gateway route table (rt-edge) and web-a's route table (rt-web) now send to the endpoint instead of
# fw1's vpc-web network interface
cat > /root/cloud/gwlb.tf <<'TF'
# The gateway load balancer's own subnet in the inspection VPC
resource "aws_subnet" "gwlb_a" {
  vpc_id            = aws_vpc.insp.id
  cidr_block        = "10.50.5.0/24"
  availability_zone = "us-east-1a"
  tags              = { Name = "gwlb-a" }
}

# The gateway load balancer: one next hop for a fleet of appliances. Its only node is in zone a and fw2 is in
# zone b, so cross-zone load balancing (off by default for a gateway load balancer) must be on.
resource "aws_lb" "gwlb" {
  name                             = "gwlb-insp"
  load_balancer_type               = "gateway"
  subnets                          = [aws_subnet.gwlb_a.id]
  enable_cross_zone_load_balancing = true
  tags                             = { Name = "gwlb-insp" }
}

# The appliances, by address, behind Geneve on UDP port 6081. The health check opens TCP port 80 on each
# (interval and thresholds are this lab's values).
resource "aws_lb_target_group" "fw" {
  name        = "fw-geneve"
  port        = 6081
  protocol    = "GENEVE"
  vpc_id      = aws_vpc.insp.id
  target_type = "ip"
  health_check {
    protocol            = "TCP"
    port                = "80"
    interval            = 10
    healthy_threshold   = 2
    unhealthy_threshold = 2
  }
}

resource "aws_lb_target_group_attachment" "fw1" {
  target_group_arn = aws_lb_target_group.fw.arn
  target_id        = "10.50.1.10"
}

resource "aws_lb_target_group_attachment" "fw2" {
  target_group_arn = aws_lb_target_group.fw.arn
  target_id        = "10.50.2.10"
}

# A gateway load balancer's listener has no port and no protocol: it takes every IP packet
resource "aws_lb_listener" "gwlb" {
  load_balancer_arn = aws_lb.gwlb.arn
  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.fw.arn
  }
}

# The security team offers the load balancer as an endpoint service; the web team's VPC connects to it
resource "aws_vpc_endpoint_service" "gwlb" {
  acceptance_required        = false
  gateway_load_balancer_arns = [aws_lb.gwlb.arn]
  tags                       = { Name = "gwlb-insp" }
}

# The gateway load balancer endpoint in vpc-web's subnet inspect-a: the target the route tables name
resource "aws_vpc_endpoint" "web" {
  vpc_id            = aws_vpc.web.id
  service_name      = aws_vpc_endpoint_service.gwlb.service_name
  vpc_endpoint_type = "GatewayLoadBalancer"
  subnet_ids        = [aws_subnet.inspect_a.id]
  tags              = { Name = "vpce-web" }
}
TF
# The two routes that named fw1's vpc-web network interface (rt-edge's 10.30.1.0/24, rt-web's 0.0.0.0/0) now name
# the endpoint
sed -i -E 's/network_interface_id *= *aws_network_interface\.fw1_web\.id/vpc_endpoint_id = aws_vpc_endpoint.web.id/' /root/cloud/*.tf
cd /root/cloud && timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
# The lab's cloud builds the new routes on the VPC router a few seconds after the API has them: wait for them, so
# the traffic of Task 2 takes the endpoint and not the route to fw1 it replaces
for i in $(seq 1 60); do
  curl -s -m 3 http://api:5001/state/wrouter.json | grep -q "10.30.1.0/24 via 10.30.8.20" && break; sleep 2
done
sleep 10
