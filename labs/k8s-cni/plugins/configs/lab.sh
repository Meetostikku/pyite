#!/usr/bin/env bash
# lab: a bare pyite/kube node with no Kubernetes running: cnitool, the reference plugins in /opt/cni/bin and
# their configurations in /etc/cni/net.d. It is also "the rest of the network" for n1's pods: a web page on
# port 8000 on both LANs.
set -euo pipefail
ip link set eth1 up
ip addr replace 192.168.10.20/24 dev eth1
ip link set eth2 up
ip addr replace 192.168.30.20/24 dev eth2
mkdir -p /etc/cni/net.d /srv/www
echo "lab" > /srv/www/index.html
pgrep -f "http.server 8000" >/dev/null || setsid nohup python3 -m http.server 8000 --directory /srv/www >/var/log/www.log 2>&1 </dev/null &
ip route replace 10.42.0.0/24 via 192.168.10.10   # n1 routes its pods; no NAT on the way back
