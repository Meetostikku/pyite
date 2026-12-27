# sw1: interface and kernel settings, run once at deploy; labctl takes this script off the node afterwards (#1854)
ip link add br0 type bridge vlan_filtering 1 stp_state 0
ip link set br0 address 02:00:00:00:0a:01
ip link add bond0 type bond mode 802.3ad lacp_rate fast miimon 100
ip link set eth1 down
ip link set eth1 master bond0
ip link set bond0 master br0
ip link set eth3 master br0
bridge vlan del dev bond0 vid 1
bridge vlan del dev eth3 vid 1
bridge vlan del dev br0 vid 1 self
bridge vlan add dev bond0 vid 10
bridge vlan add dev bond0 vid 20
bridge vlan add dev eth3 vid 10 pvid untagged
bridge vlan add dev br0 vid 10 self
bridge vlan add dev br0 vid 20 self
ip link add link br0 name vlan10 type vlan id 10
ip link add link br0 name vlan20 type vlan id 20
ip link set eth1 up
ip link set eth2 up
ip link set bond0 up
ip link set br0 up
ip link set vlan10 up
ip link set vlan20 up
sysctl -qw net.ipv4.ip_forward=1
