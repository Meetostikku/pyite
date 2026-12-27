#!/bin/bash
# Task 2: an internet-facing Application Load Balancer in both public subnets, a target group with web1 and web2
# (one per zone) by address, and a listener on port 80. The web servers accept port 80 from the load balancer's
# security group.
cat > /root/cloud/lb.tf <<'TF'
resource "aws_security_group" "lb" {
  name   = "lb"
  vpc_id = aws_vpc.prod.id
}

resource "aws_security_group_rule" "lb_in" {
  security_group_id = aws_security_group.lb.id
  type              = "ingress"
  protocol          = "tcp"
  from_port         = 80
  to_port           = 80
  cidr_blocks       = ["0.0.0.0/0"]
}

resource "aws_security_group_rule" "lb_out" {
  security_group_id = aws_security_group.lb.id
  type              = "egress"
  protocol          = "tcp"
  from_port         = 80
  to_port           = 80
  cidr_blocks       = [aws_vpc.prod.cidr_block]
}

resource "aws_security_group_rule" "web_from_lb" {
  security_group_id        = aws_security_group.web.id
  type                     = "ingress"
  protocol                 = "tcp"
  from_port                = 80
  to_port                  = 80
  source_security_group_id = aws_security_group.lb.id
}

resource "aws_lb" "web" {
  name               = "lb-web"
  load_balancer_type = "application"
  internal           = false
  subnets            = [for s in aws_subnet.public : s.id]
  security_groups    = [aws_security_group.lb.id]
}

resource "aws_lb_target_group" "web" {
  name        = "tg-web"
  port        = 80
  protocol    = "HTTP"
  target_type = "ip"
  vpc_id      = aws_vpc.prod.id
  health_check {
    path = "/"
  }
}

resource "aws_lb_target_group_attachment" "web" {
  for_each         = aws_network_interface.web
  target_group_arn = aws_lb_target_group.web.arn
  target_id        = each.value.private_ip
  port             = 80
}

resource "aws_lb_listener" "web" {
  load_balancer_arn = aws_lb.web.arn
  port              = 80
  protocol          = "HTTP"
  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.web.arn
  }
}
TF
cd /root/cloud || exit 1
timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
