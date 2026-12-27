#!/bin/sh
# fabric, hv1, hv2: the overlay's underlay routers forward IPv4. The links between the hosts and the fabric carry
# VXLAN, 50 bytes more than a VM's 1500-byte packet, and a VXLAN tunnel endpoint must not fragment (RFC 7348 §4.3),
# so they get a larger MTU (this lab's value: 9000). The VM-facing ports stay at 1500 and come up without addresses.
ip route del default dev eth0 2>/dev/null || true
sysctl -qw net.ipv4.ip_forward=1
# loose reverse-path filtering: a reply may come back over the VPC's layer 3 VNI while the subnet is also connected
sysctl -qw net.ipv4.conf.all.rp_filter=2
sysctl -qw net.ipv4.conf.default.rp_filter=2
case $(cat /etc/hostname) in
  fabric) under="eth1 eth2" vm="" ;;
  *) under="eth1" vm="eth2 eth3" ;;
esac
for p in $under; do ip link show "$p" >/dev/null 2>&1 && ip link set "$p" mtu 9000 up; done
for p in $vm; do ip link show "$p" >/dev/null 2>&1 && ip link set "$p" mtu 1500 up; done
exit 0
