#!/usr/bin/env bash
set -euo pipefail
ip netns add ns-nat 2>/dev/null || true
ip -n ns-nat link set lo up

if ! ip link show veth-nat >/dev/null 2>&1; then
  ip link add veth-nat type veth peer name nat-eth0
  ip link set nat-eth0 netns ns-nat
fi

ip addr replace 10.50.0.1/24 dev veth-nat
ip link set veth-nat up
ip -n ns-nat addr replace 10.50.0.2/24 dev nat-eth0
ip -n ns-nat link set nat-eth0 up
ip -n ns-nat route replace default via 10.50.0.1 dev nat-eth0

sysctl -w net.ipv4.ip_forward=1 >/dev/null

nft list table ip lab_nat >/dev/null 2>&1 || nft add table ip lab_nat
nft list chain ip lab_nat postrouting >/dev/null 2>&1 || \
  nft 'add chain ip lab_nat postrouting { type nat hook postrouting priority srcnat; policy accept; }'
nft list chain ip lab_nat postrouting | grep -q 'oifname "eth1" masquerade' || \
  nft add rule ip lab_nat postrouting oifname "eth1" masquerade
