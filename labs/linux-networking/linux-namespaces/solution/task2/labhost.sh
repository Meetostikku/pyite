#!/usr/bin/env bash
set -euo pipefail
ip link show veth-ns1 >/dev/null 2>&1 || ip -n ns1 link show veth-ns1 >/dev/null 2>&1 || \
  ip link add veth-ns1 type veth peer name veth-ns2
ip link show veth-ns1 >/dev/null 2>&1 && ip link set veth-ns1 netns ns1 || true
ip link show veth-ns2 >/dev/null 2>&1 && ip link set veth-ns2 netns ns2 || true
ip -n ns1 addr replace 10.10.0.1/24 dev veth-ns1
ip -n ns2 addr replace 10.10.0.2/24 dev veth-ns2
ip -n ns1 link set veth-ns1 up
ip -n ns2 link set veth-ns2 up
