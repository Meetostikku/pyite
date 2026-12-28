# leaf2: interface and kernel settings, run once at deploy; labctl takes this script off the node afterwards (#1854)
sysctl -qw net.ipv4.fib_multipath_hash_policy=1
ip link set eth3 mtu 1400
tc qdisc replace dev eth3 root handle 1: htb default 10
tc class add dev eth3 parent 1: classid 1:10 htb rate 8mbit ceil 8mbit
tc qdisc add dev eth3 parent 1:10 handle 13: red limit 60000 min 6000 max 18000 avpkt 1500 burst 7 bandwidth 8mbit probability 0.1
