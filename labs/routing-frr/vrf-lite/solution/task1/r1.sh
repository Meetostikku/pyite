# a VRF on Linux is a device with its own routing table; FRR follows the kernel
ip link add blue type vrf table 20
ip link set blue up
ip route add table 20 unreachable default metric 4278198272
ip link set eth2 master blue
vtysh -c 'configure terminal' -c 'interface eth2 vrf blue' -c 'ip address 192.168.1.1/24' -c 'end'
