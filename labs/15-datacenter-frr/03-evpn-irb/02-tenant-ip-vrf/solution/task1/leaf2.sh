# IP-VRF tenant-a: a Linux VRF device bound to routing table 1001; the gateway bridge joins it
ip link add tenant-a type vrf table 1001 2>/dev/null || true
ip link set tenant-a up
ip link set br20 master tenant-a
# A miss in table 1001 must stop here, not fall through to the main table (and out of eth0)
ip route replace unreachable default metric 4278198272 vrf tenant-a
