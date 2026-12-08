# Give the camera VLAN its own routing table: VRF iot uses kernel table 30
ip link show iot >/dev/null 2>&1 || ip link add iot type vrf table 30
ip link set iot up
ip link set eth1.30 master iot
# Without this, a lookup that finds nothing in table 30 falls through to the main table
ip route replace unreachable default metric 4278198272 vrf iot
