#!/bin/bash
# vrouter: the VPC's router, the software-defined network a cloud runs for you. You never log in to it in a real
# cloud; here its node agent applies what cloudsync derives from the API (route tables, the attachment's link,
# security groups) and logs each command to /var/log/cloudsync.log.
pkill lldpd 2>/dev/null
ip addr replace 10.250.0.21/24 dev eth3
ip link set eth3 mtu 1500 up
setsid nohup pyite-cloudsync-agent --node vrouter >/dev/null 2>&1 < /dev/null &
