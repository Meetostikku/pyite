#!/bin/bash
# sw1: the office LAN switch, eth1 r1, eth2 alice, eth3 bob, eth4 eve. It learns no addresses
# (ageing time 0), so it floods every frame out of every port, like a hub or a mirror port: whatever
# alice and bob send, eve receives too.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1
ip link add br0 type bridge stp_state 0 ageing_time 0
for i in eth1 eth2 eth3 eth4; do ip link set $i master br0; ip link set $i up; done
ip link set br0 up
ip route del default dev eth0 2>/dev/null || true
