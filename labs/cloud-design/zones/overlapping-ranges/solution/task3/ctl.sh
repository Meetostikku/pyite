#!/bin/bash
# Task 3: web's security group lets HTTP in from the two routable ranges, where the NAT gateways' addresses are
cat > /root/cloud/overlap-web.tf <<'TF'
# vmx and vmy arrive from their NAT gateways' addresses, in the routable ranges: allow HTTP from those ranges only
resource "aws_security_group_rule" "web_from_routable" {
  security_group_id = aws_security_group.web.id
  type              = "ingress"
  protocol          = "tcp"
  from_port         = 80
  to_port           = 80
  cidr_blocks       = values(local.routable)
}
TF
cd /root/cloud || exit 1
timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
