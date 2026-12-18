#!/usr/bin/env bash
set -euo pipefail
ip link set eth1 up
ip addr replace 192.168.10.10/24 dev eth1
ip route replace 192.168.20.0/24 via 192.168.10.1 dev eth1
sysctl -w net.ipv4.ip_forward=0 >/dev/null
