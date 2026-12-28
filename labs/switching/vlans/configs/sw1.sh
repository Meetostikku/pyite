# sw1 (room A): already set up. Copy it for sw2.
#   eth1 -> pc1, access port in VLAN 10 (Sales)
#   eth2 -> pc2, access port in VLAN 20 (Engineering)
#   eth3 -> sw2, trunk: VLANs 10 and 20 tagged, native VLAN 1 untagged
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1
ip link add br0 type bridge stp_state 0 vlan_filtering 1
for i in eth1 eth2 eth3; do ip link set $i mtu 1500; ip link set $i master br0; ip link set $i up; done
bridge vlan add dev eth1 vid 10 pvid untagged; bridge vlan del dev eth1 vid 1
bridge vlan add dev eth2 vid 20 pvid untagged; bridge vlan del dev eth2 vid 1
bridge vlan add dev eth3 vid 10
bridge vlan add dev eth3 vid 20
ip link set br0 up
ip route del default dev eth0 2>/dev/null || true
