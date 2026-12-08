# an IP-in-IP tunnel between the same two public addresses (safe to run twice)
ip link show ipip1 >/dev/null 2>&1 || ip link add ipip1 type ipip local 10.0.1.0 remote 10.0.2.1 ttl 64
ip link set ipip1 up
