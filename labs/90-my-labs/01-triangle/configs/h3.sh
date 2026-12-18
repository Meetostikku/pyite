# host setup, run once after links come up
ip addr replace 192.168.3.10/24 dev eth1
ip route replace 10.0.0.0/8 via 192.168.3.1 dev eth1
ip route replace 192.168.0.0/16 via 192.168.3.1 dev eth1
ip route replace 172.16.0.0/12 via 192.168.3.1 dev eth1
