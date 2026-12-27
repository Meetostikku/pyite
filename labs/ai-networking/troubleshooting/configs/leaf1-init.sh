# leaf1: interface and kernel settings, run once at deploy; labctl takes this script off the node afterwards (#1854)
sysctl -qw net.ipv4.fib_multipath_hash_policy=0
