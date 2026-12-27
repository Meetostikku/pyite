#!/bin/bash
# vrb: vpc-data's router, built by cloudsync like vra. Ports: eth1 db1, eth2 the provider control network, eth3 rsb
# (the VPC's resolver). vpc-data has no attachment: it never talks to the data center.
pkill lldpd 2>/dev/null
ip addr replace 10.250.0.22/24 dev eth2
ip link set eth2 mtu 1500 up
setsid nohup pyite-cloudsync-agent --server http://10.250.0.5:5001 --node vrb >/dev/null 2>&1 < /dev/null &
