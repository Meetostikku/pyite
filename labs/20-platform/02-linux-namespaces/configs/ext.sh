#!/usr/bin/env bash
set -euo pipefail
ip link set eth1 up
ip addr replace 192.168.20.10/24 dev eth1
ip route replace 192.168.10.0/24 via 192.168.20.1 dev eth1
ip route replace 10.0.0.0/8 via 192.168.20.1 dev eth1
