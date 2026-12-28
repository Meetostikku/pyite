#!/bin/bash
# ovm1 (on hv1), ovm2 and ovm3 (on hv2): VMs of vpc-dev, 10.34.0.0/16, spread over two hypervisor hosts. ovm1 and
# ovm2 share subnet 10.34.1.0/24; ovm3 is in 10.34.2.0/24. Each VM's router is .1 of its subnet, which every host
# answers for itself, as a cloud's virtual switch does.
pkill lldpd 2>/dev/null
h=$(cat /etc/hostname)
case $h in
  ovm1) a=10.34.1.11/24 g=10.34.1.1 m=02:00:0a:22:01:0b ;;
  ovm2) a=10.34.1.12/24 g=10.34.1.1 m=02:00:0a:22:01:0c ;;
  ovm3) a=10.34.2.13/24 g=10.34.2.1 m=02:00:0a:22:02:0d ;;
esac
sysctl -qw net.ipv6.conf.eth1.disable_ipv6=1
ip link set eth1 down
ip link set eth1 address "$m" mtu 1500
ip link set eth1 up
ip addr replace "$a" dev eth1
ip route replace default via "$g" dev eth1
