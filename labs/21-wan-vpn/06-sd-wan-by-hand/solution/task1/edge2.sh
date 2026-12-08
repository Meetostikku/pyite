# the replies: from source port 5004 (voice) and 5201 (bulk), same paths as the requests
ip route replace default dev wgm table 100
ip route replace default dev wgi table 200
ip rule del priority 100 2>/dev/null
ip rule add priority 100 iif eth1 to 10.1.0.0/24 ipproto udp sport 5004 lookup 100
ip rule del priority 200 2>/dev/null
ip rule add priority 200 iif eth1 to 10.1.0.0/24 ipproto tcp sport 5201 lookup 200
