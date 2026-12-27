#!/usr/bin/env bash
# client: a user's machine on leaf2's users' LAN, outside the cluster. It runs the pyite/kube image only for its
# tools (curl, openssl, grpcurl and the lab certificate authority's certificate); k3s never starts here.
set -euo pipefail
ip link set eth1 up
ip addr replace 192.168.20.100/24 dev eth1
ip route replace 192.168.0.0/16 via 192.168.20.1
ip route replace 10.255.0.0/24 via 192.168.20.1
ip route replace 198.51.100.0/24 via 192.168.20.1
