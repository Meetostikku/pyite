# ext1: a host on the Internet (documentation range, RFC 5737).
ip link set eth1 mtu 1500
ip addr add 203.0.113.10/24 dev eth1
ip route replace 192.168.0.0/16 via 203.0.113.1
true
