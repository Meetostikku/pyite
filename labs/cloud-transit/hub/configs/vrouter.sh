#!/bin/bash
# r-prod, r-dev, r-shared, r-egress, r-west: each VPC's router, the software-defined network a cloud runs for you.
# You never log in to it in a real cloud; here its node agent applies what cloudsync derives from the API (route
# tables, the attachment's link, security groups) and logs each command to /var/log/cloudsync.log.
# Its control address comes from PYITE_CTRL (set per node in the topology).
pkill lldpd 2>/dev/null
ip route del default dev eth0 2>/dev/null
ip addr replace "$PYITE_CTRL/24" dev eth3
ip link set eth3 mtu 1500 up
setsid nohup pyite-cloudsync-agent --node "$(cat /etc/hostname)" >/dev/null 2>&1 < /dev/null &
