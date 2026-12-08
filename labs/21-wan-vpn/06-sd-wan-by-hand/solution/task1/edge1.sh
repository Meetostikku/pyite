# voice (UDP destination port 5004) prefers the private WAN, bulk (TCP destination port 5201) the Internet
ip route replace default dev wgm table 100
ip route replace default dev wgi table 200
ip rule del priority 100 2>/dev/null
ip rule add priority 100 iif eth1 to 10.9.0.0/24 ipproto udp dport 5004 lookup 100
ip rule del priority 200 2>/dev/null
ip rule add priority 200 iif eth1 to 10.9.0.0/24 ipproto tcp dport 5201 lookup 200
