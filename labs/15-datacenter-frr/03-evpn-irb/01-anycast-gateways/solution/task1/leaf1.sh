# Distributed anycast gateway: MAC-VRF vlan10's bridge gets the shared gateway MAC and address
ip link set br10 address 00:00:5e:00:01:01
ip addr replace 192.168.10.1/24 dev br10
