#!/bin/bash
# arouter: vpc-app's VPC router (10.40.0.0/16): app1 and the transit gateway attachment.
# It is the software-defined network a cloud runs for you: you never log in to it in a real cloud. Here its
# node agent applies what cloudsync derives from the API (subnets, route tables, security groups, and in this
# module flow logs, mirror sessions and gateway route tables) and logs each command to /var/log/cloudsync.log.
pkill lldpd 2>/dev/null
ip addr replace 10.250.0.22/24 dev eth3
ip link set eth3 mtu 1500 up
setsid nohup pyite-cloudsync-agent --node arouter >/dev/null 2>&1 < /dev/null &
