#!/usr/bin/env bash
# lab: the cluster LAN's switch (bridge br0 over eth1 to n1 and eth2 to n2) and a server outside the cluster on
# it (192.168.10.20), with a web page on port 8000. It has no route to the pod networks.
set -euo pipefail
ip link show br0 >/dev/null 2>&1 || ip link add br0 type bridge stp_state 0
ip link set eth1 master br0; ip link set eth2 master br0
ip link set eth1 up; ip link set eth2 up; ip link set br0 up
ip addr replace 192.168.10.20/24 dev br0
mkdir -p /srv/www
echo "lab" > /srv/www/index.html
pgrep -f "http.server 8000" >/dev/null || setsid nohup python3 -m http.server 8000 --directory /srv/www >/var/log/www.log 2>&1 </dev/null &
