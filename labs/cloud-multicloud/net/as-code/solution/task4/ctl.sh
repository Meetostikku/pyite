#!/bin/bash
# Task 4: the colleague's change in the console, the plan that finds it, the resource it belongs to, and the code
# applied again, which takes the change back out
cloud-console open-ssh
cd /root/cloud && timeout -k 30 100 tofu plan -input=false -no-color | grep -E "^  # .* will be updated in-place" | head -1
echo module.app.aws_security_group.vm > /root/answers/drift
timeout -k 30 300 tofu apply -auto-approve -input=false -no-color
