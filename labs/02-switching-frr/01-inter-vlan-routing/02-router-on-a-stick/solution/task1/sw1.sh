# eth3 (to r1) becomes a trunk: VLANs 10 and 20 tagged, no untagged VLAN. eth4 leaves VLAN 20 and goes down.
bridge vlan del dev eth3 vid 10 2>/dev/null
bridge vlan add dev eth3 vid 10
bridge vlan add dev eth3 vid 20
bridge vlan del dev eth4 vid 20 2>/dev/null
ip link set eth4 down
