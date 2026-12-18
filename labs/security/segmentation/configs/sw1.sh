# sw1: a VLAN-aware access switch. eth1 trunk to r1 (VLANs 10, 20, 30), eth2 pc1 (10), eth3 srv1 (20),
# eth4 srv2 (20), eth5 cam1 (30)
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1
ip link add br0 type bridge stp_state 0 vlan_filtering 1
for i in eth1 eth2 eth3 eth4 eth5; do ip link set $i mtu 1500; ip link set $i master br0; ip link set $i up; done
bridge vlan del dev eth1 vid 1
for v in 10 20 30; do bridge vlan add dev eth1 vid $v; done
p=eth2; v=10; bridge vlan add dev $p vid $v pvid untagged; bridge vlan del dev $p vid 1
for p in eth3 eth4; do bridge vlan add dev $p vid 20 pvid untagged; bridge vlan del dev $p vid 1; done
bridge vlan add dev eth5 vid 30 pvid untagged; bridge vlan del dev eth5 vid 1
ip link set br0 up
ip route del default dev eth0 2>/dev/null || true
