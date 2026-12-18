# a GRE tunnel from this router's public address to the other office's (safe to run twice)
ip link show gre1 >/dev/null 2>&1 || ip link add gre1 type gre local 10.0.1.0 remote 10.0.2.1 ttl 64
ip link set gre1 up
