#!/bin/bash
# web1 (zone a), web2 (zone b): virtual machines (VMs) in vpc-prod. Each serves "hello from web1" (or web2) on
# port 80. Its host agent (on eth9, the host's side of the cloud) gives it the addresses its network interface has
# in the API, as a cloud's DHCP does; until your OpenTofu creates that interface, the VM has no address at all.
pkill lldpd 2>/dev/null
h=$(cat /etc/hostname)
case $h in web1) a=10.250.0.31 ;; web2) a=10.250.0.32 ;; esac
ip link set eth1 mtu 1500 up
ip addr replace "$a/24" dev eth9
ip link set eth9 mtu 1500 up
setsid nohup pyite-cloudsync-agent --node "$h" >/dev/null 2>&1 < /dev/null &
