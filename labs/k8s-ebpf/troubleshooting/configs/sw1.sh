#!/bin/sh
# sw1: the lab LAN 192.168.10.0/24, one Linux bridge joining n1 (eth1), lab (eth2) and reg (eth3).
ip link add br0 type bridge stp_state 0 2>/dev/null || true
# MTU 1500 on every port: native XDP on a veth needs its peer's MTU to fit in one page (lab's port filter on eth1)
for i in eth1 eth2 eth3; do ip link set "$i" mtu 1500; ip link set "$i" master br0; ip link set "$i" up; done
ip link set br0 up
