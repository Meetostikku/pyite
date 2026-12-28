#!/bin/bash
# srv: a head office file server. iperf3 listens on port 5201 (started by the image).
ip link set eth1 mtu 1500
ip addr add 10.0.20.10/24 dev eth1; ip link set eth1 up
ip route replace default via 10.0.20.1
ethtool -K eth1 tso off gso off gro off >/dev/null 2>&1
# a second iperf3 server, so a flood and an upload can run at once
iperf3 -s -p 5202 -D --server-bitrate-limit 50M/2 >/dev/null 2>&1
