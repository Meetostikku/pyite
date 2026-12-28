# Task 2: r1 streams BMP to the collector, then the r1–r2 link flaps for 2 seconds
vtysh -c 'configure terminal' -c 'router bgp 65001' -c 'bmp targets collector' \
  -c 'bmp monitor ipv4 unicast post-policy' -c 'bmp connect 192.168.1.10 port 1790 min-retry 1000 max-retry 2000'
sleep 5
vtysh -c 'configure terminal' -c 'interface eth2' -c 'shutdown'
sleep 2
vtysh -c 'configure terminal' -c 'interface eth2' -c 'no shutdown'
sleep 12
