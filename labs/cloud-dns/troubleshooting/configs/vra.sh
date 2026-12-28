#!/bin/bash
# vra: vpc-app's router, the software-defined network a cloud runs for you. You never log in
# to it in a real cloud; here its node agent applies what cloudsync derives from the API (route tables, security
# groups, the routes to the resolver and to private endpoints) and logs each command to /var/log/cloudsync.log.
# Ports: eth1 app1, eth2 the transit gateway attachment, eth3 the provider control network, eth4 and eth5 svc (the
# services behind the private endpoints of the last lab), eth6 rsa (the VPC's resolver).
pkill lldpd 2>/dev/null
ip addr replace 10.250.0.21/24 dev eth3
ip link set eth3 mtu 1500 up
setsid nohup pyite-cloudsync-agent --server http://10.250.0.5:5001 --node vra >/dev/null 2>&1 < /dev/null &
