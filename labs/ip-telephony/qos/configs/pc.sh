#!/bin/bash
# pc: a branch office computer on the data LAN. Its uploads to srv are the bulk traffic.
ip link set eth1 mtu 1500
ip addr add 10.0.3.10/24 dev eth1; ip link set eth1 up
ip route replace default via 10.0.3.1
# one TCP segment per packet, so r1's queue counts real packets
ethtool -K eth1 tso off gso off gro off >/dev/null 2>&1
