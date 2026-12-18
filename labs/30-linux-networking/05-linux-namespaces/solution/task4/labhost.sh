#!/usr/bin/env bash
set -euo pipefail
ip netns add rtr 2>/dev/null || true
ip -n rtr link set lo up
ip netns exec rtr sysctl -w net.ipv4.ip_forward=1 >/dev/null

if ! ip -n rtr link show rtr-a >/dev/null 2>&1; then
  ip link add rtr-a type veth peer name ns1-rtr
  ip link set rtr-a netns rtr
  ip link set ns1-rtr netns ns1
fi
if ! ip -n rtr link show rtr-b >/dev/null 2>&1; then
  ip link add rtr-b type veth peer name ns3-rtr
  ip link set rtr-b netns rtr
  ip link set ns3-rtr netns ns3
fi

ip -n rtr addr replace 10.30.1.1/24 dev rtr-a
ip -n rtr link set rtr-a up
ip -n rtr addr replace 10.30.2.1/24 dev rtr-b
ip -n rtr link set rtr-b up

ip -n ns1 addr replace 10.30.1.2/24 dev ns1-rtr
ip -n ns1 link set ns1-rtr up
ip -n ns1 route replace 10.30.2.0/24 via 10.30.1.1 dev ns1-rtr

ip -n ns3 addr replace 10.30.2.2/24 dev ns3-rtr
ip -n ns3 link set ns3-rtr up
ip -n ns3 route replace 10.30.1.0/24 via 10.30.2.1 dev ns3-rtr

ip -n rtr route replace 10.30.2.0/24 dev rtr-b table 100
ip -n rtr rule show | grep -q "from 10.30.1.0/24 lookup 100" || \
  ip -n rtr rule add from 10.30.1.0/24 lookup 100 pref 200

ip -n rtr link show vrf-red >/dev/null 2>&1 || \
  ip -n rtr link add vrf-red type vrf table 200
ip -n rtr link set vrf-red up
ip -n rtr link show dum-red >/dev/null 2>&1 || \
  ip -n rtr link add dum-red type dummy
ip -n rtr link set dum-red master vrf-red
ip -n rtr addr replace 10.99.0.1/24 dev dum-red
ip -n rtr link set dum-red up
