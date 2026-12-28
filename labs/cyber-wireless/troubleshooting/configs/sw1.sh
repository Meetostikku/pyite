#!/bin/sh
# sw1: the office switch (a Linux bridge with VLAN filtering).
# eth1 ap1 (trunk), eth2 r1 (trunk, the uplink), eth3 radius (access 30), eth4 srv1 (access 30).
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1
ip link add br0 type bridge vlan_filtering 1 2>/dev/null || true
for i in eth1 eth2 eth3 eth4; do ip link set $i master br0; ip link set $i up; done
ip link set br0 up
for v in 10 20 30 40; do bridge vlan add dev eth1 vid $v; done
for v in 10 30 40; do bridge vlan add dev eth2 vid $v; done
bridge vlan del dev eth1 vid 1; bridge vlan del dev eth2 vid 1
for i in eth3 eth4; do bridge vlan add dev $i vid 30 pvid untagged; bridge vlan del dev $i vid 1; done
