#!/bin/bash
# wrouter: vpc-web's VPC router (10.30.0.0/16): web1, the sensor, the appliance fw1's second interface, the internet gateway, the gateway load balancer endpoint and the transit gateway attachment.
# It is the software-defined network a cloud runs for you: you never log in to it in a real cloud. Here its
# node agent applies what cloudsync derives from the API (subnets, route tables, security groups, and in this
# module flow logs, mirror sessions and gateway route tables) and logs each command to /var/log/cloudsync.log.
pkill lldpd 2>/dev/null
ip addr replace 10.250.0.21/24 dev eth7
ip link set eth7 mtu 1500 up
setsid nohup pyite-cloudsync-agent --node wrouter >/dev/null 2>&1 < /dev/null &
