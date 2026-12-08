#!/usr/bin/env bash
set -euo pipefail
ip netns add clab-r1 2>/dev/null || true
ip netns add clab-h1 2>/dev/null || true
ip -n clab-r1 link set lo up
ip -n clab-h1 link set lo up

if ! ip -n clab-r1 link show eth1 >/dev/null 2>&1; then
  ip link add clab-veth0 type veth peer name clab-veth1
  ip link set clab-veth0 netns clab-r1
  ip link set clab-veth1 netns clab-h1
  ip -n clab-r1 link set clab-veth0 name eth1
  ip -n clab-h1 link set clab-veth1 name eth1
fi

ip -n clab-r1 addr replace 192.168.60.1/24 dev eth1
ip -n clab-r1 link set eth1 up
ip -n clab-h1 addr replace 192.168.60.10/24 dev eth1
ip -n clab-h1 link set eth1 up
ip -n clab-h1 route replace default via 192.168.60.1 dev eth1
