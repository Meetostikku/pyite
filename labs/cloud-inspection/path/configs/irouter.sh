#!/bin/bash
# irouter: vpc-insp's VPC router, the inspection VPC (10.50.0.0/16): the appliances fw1 and fw2, the gateway load balancer and the two zones of the transit gateway attachment.
# It is the software-defined network a cloud runs for you: you never log in to it in a real cloud. Here its
# node agent applies what cloudsync derives from the API (subnets, route tables, security groups, and in this
# module flow logs, mirror sessions and gateway route tables) and logs each command to /var/log/cloudsync.log.
pkill lldpd 2>/dev/null
ip addr replace 10.250.0.23/24 dev eth6
ip link set eth6 mtu 1500 up
setsid nohup pyite-cloudsync-agent --node irouter >/dev/null 2>&1 < /dev/null &
