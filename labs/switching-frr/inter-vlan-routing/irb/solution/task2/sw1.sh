# One VLAN interface per VLAN on the bridge (the IRB), each holding that VLAN's gateway address.
bridge vlan add dev br0 vid 10 self
bridge vlan add dev br0 vid 20 self
ip link show vlan10 >/dev/null 2>&1 || ip link add link br0 name vlan10 type vlan id 10
ip link show vlan20 >/dev/null 2>&1 || ip link add link br0 name vlan20 type vlan id 20
ip addr replace 192.168.10.1/24 dev vlan10
ip addr replace 192.168.20.1/24 dev vlan20
ip link set vlan10 up
ip link set vlan20 up
