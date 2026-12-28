# r1: interface and kernel settings, run once at deploy; labctl takes this script off the node afterwards (#1854)
ip route del default dev eth0 2>/dev/null || true
sysctl -qw net.ipv4.fib_multipath_hash_policy=1
