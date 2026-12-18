ip link add bond0 type bond mode 802.3ad lacp_rate fast xmit_hash_policy layer3+4 miimon 100
ip link set eth1 down
ip link set eth2 down
ip link set eth1 master bond0
ip link set eth2 master bond0
ip link set bond0 up
ip addr add 192.168.10.10/24 dev bond0
ip route replace 192.168.0.0/16 via 192.168.10.1
(while sleep 5; do ping -c1 -W1 192.168.10.1 >/dev/null; done) &   # a little steady traffic, so the leaves keep h1 learned
