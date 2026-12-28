#!/usr/bin/env bash
# client: outside the cluster, on leaf2's users' LAN. It runs the shop's order database (orders-db, TCP 5432,
# a socat banner standing in for a real database) at 192.168.20.100.
set -euo pipefail
ip link set eth1 up
ip addr replace 192.168.20.100/24 dev eth1
ip route replace 192.168.0.0/16 via 192.168.20.1
ip route replace 10.255.0.0/24 via 192.168.20.1
pgrep -f 'TCP-LISTEN:5432' >/dev/null ||
  setsid socat TCP-LISTEN:5432,bind=192.168.20.100,fork,reuseaddr SYSTEM:'echo orders-db' >/dev/null 2>&1 </dev/null &
