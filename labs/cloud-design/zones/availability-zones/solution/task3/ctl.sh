#!/bin/bash
# Task 3: health checks every 5 s, a target out after 2 failures and back after 2 successes: the health_check block
# of the target group in lb.tf (before this task the lab shows inter 30s fall 3 rise 3 and timeout check 5s)
sed -i 's|^    path = "/"$|    path                = "/"\n    interval            = 5\n    timeout             = 2\n    healthy_threshold   = 2\n    unhealthy_threshold = 2\n    matcher             = "200"|' /root/cloud/lb.tf
grep -q "interval            = 5" /root/cloud/lb.tf || { echo "lb.tf has no health_check block to change"; exit 1; }
cd /root/cloud || exit 1
timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
