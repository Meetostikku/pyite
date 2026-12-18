# Server NIC at the standard 1500-byte MTU (the fabric links run jumbo frames)
ip link set eth1 mtu 1500
ip addr add 192.168.10.10/24 dev eth1
