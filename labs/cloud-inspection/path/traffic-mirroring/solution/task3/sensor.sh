#!/bin/sh
# Task 3: a VXLAN device that takes the copies apart. It listens on UDP 4789 on eth1's address and hands every
# packet with VNI 4242 over, without its outer headers, as a frame arriving on mirror0. nolearning: it only
# receives, so it keeps no table of where the inner addresses live.
ip link show mirror0 >/dev/null 2>&1 || \
  ip link add mirror0 type vxlan id 4242 dstport 4789 local 10.30.9.10 dev eth1 nolearning
ip link set mirror0 up
