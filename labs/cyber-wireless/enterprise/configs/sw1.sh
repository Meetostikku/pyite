#!/bin/sh
# sw1: an access switch (a Linux bridge with VLAN filtering). It trunks the user VLANs to ap1 and r1,
# and gives the server VLAN to radius and srv1. eth1 ap1 (trunk 10,20), eth2 r1 (trunk 10,20,30),
# eth3 radius (access 30), eth4 srv1 (access 30).
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1
ip link add br0 type bridge vlan_filtering 1
for i in eth1 eth2 eth3 eth4; do ip link set $i master br0; ip link set $i up; done
ip link set br0 up
# trunks
bridge vlan add dev eth1 vid 10; bridge vlan add dev eth1 vid 20; bridge vlan add dev eth1 vid 30; bridge vlan del dev eth1 vid 1
bridge vlan add dev eth2 vid 10; bridge vlan add dev eth2 vid 20; bridge vlan add dev eth2 vid 30; bridge vlan del dev eth2 vid 1
# access ports (VLAN 30)
bridge vlan add dev eth3 vid 30 pvid untagged; bridge vlan del dev eth3 vid 1
bridge vlan add dev eth4 vid 30 pvid untagged; bridge vlan del dev eth4 vid 1
