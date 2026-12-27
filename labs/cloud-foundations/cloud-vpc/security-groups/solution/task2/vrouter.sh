# Task 2: put the load balancer (10.20.1.30) in sg-web. sg-app's rule refers to the group, so it
# now allows the load balancer without being edited.
nft add element inet vpc sg_web_members '{ 10.20.1.30 }'
