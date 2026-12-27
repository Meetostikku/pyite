#!/usr/bin/env bash
# client: outside the cluster, on leaf2's users' LAN. Two small web servers stand in for package repositories:
# repo.example at 192.168.20.100 and mirror.example at 192.168.20.101, TCP 80 each. NF_LISTEN (tcp:22, in the
# .clab.yml) keeps the image's own web server off port 80, so these two get it.
set -euo pipefail
ip link set eth1 up
ip addr replace 192.168.20.100/24 dev eth1
ip addr replace 192.168.20.101/24 dev eth1
ip route replace 192.168.0.0/16 via 192.168.20.1
ip route replace 10.255.0.0/24 via 192.168.20.1
for s in repo:100 mirror:101; do
  n=${s%:*}; a=192.168.20.${s#*:}
  mkdir -p /srv/$n && echo $n >/srv/$n/index.html
  pgrep -f "http.server 80 --bind $a" >/dev/null ||
    setsid python3 -m http.server 80 --bind $a --directory /srv/$n >/dev/null 2>&1 </dev/null &
done
