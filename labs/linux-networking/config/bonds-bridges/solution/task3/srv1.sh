ip netns add vm1 2>/dev/null || true
ip link show vm1-port >/dev/null 2>&1 || ip link add vm1-port type veth peer name eth0 netns vm1
ip link set vm1-port master br0
ip link set vm1-port up
ip netns exec vm1 ip link set lo up
ip netns exec vm1 ip link set eth0 up
ip netns exec vm1 ip addr replace 192.168.4.20/24 dev eth0
ip netns exec vm1 ip route replace default via 192.168.4.1
