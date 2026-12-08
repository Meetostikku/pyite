# sw2: floor access switch (Linux). bond0 = eth1 + eth2 (LACP) up to sw1, a trunk for VLANs 10 and 20.
#   eth3 -> pc1 (Sales, VLAN 10), eth4 -> pc2 (Engineering, VLAN 20)
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1
ip link add br0 type bridge stp_state 0 vlan_filtering 1
ip link set br0 address 02:00:00:00:0b:02
ip link add bond0 type bond mode 802.3ad lacp_rate fast miimon 100
for i in eth1 eth2; do ip link set $i down; ip link set $i mtu 1500; ip link set $i master bond0; done
ip link set bond0 master br0
for i in eth3 eth4; do ip link set $i mtu 1500; ip link set $i master br0; done
for i in eth1 eth2 eth3 eth4 bond0; do ip link set $i up; done
bridge vlan add dev eth3 vid 20 pvid untagged; bridge vlan del dev eth3 vid 1
bridge vlan add dev eth4 vid 20 pvid untagged; bridge vlan del dev eth4 vid 1
bridge vlan add dev bond0 vid 10
ip link set br0 up
ip route del default dev eth0 2>/dev/null || true
