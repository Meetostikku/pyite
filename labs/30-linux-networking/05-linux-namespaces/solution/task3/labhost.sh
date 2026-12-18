#!/usr/bin/env bash
set -euo pipefail
ip netns add ns3 2>/dev/null || true
ip -n ns3 link set lo up

ip link show br0 >/dev/null 2>&1 || ip link add br0 type bridge vlan_filtering 1 stp_state 0
ip link set br0 type bridge vlan_filtering 1 stp_state 0
ip link set br0 up

for pair in "1:ns1:10.20.0.1/24:10" "2:ns2:10.20.0.2/24:10" "3:ns3:10.20.0.3/24:20"; do
  IFS=: read -r idx ns addr vid <<<"$pair"
  host_if="veth-b${idx}"
  ns_if="eth-br"
  if ! ip link show "$host_if" >/dev/null 2>&1; then
    ip link add "$host_if" type veth peer name "tmp-b${idx}"
    ip link set "tmp-b${idx}" netns "$ns"
    ip -n "$ns" link set "tmp-b${idx}" name "$ns_if"
  fi
  ip link set "$host_if" master br0
  ip link set "$host_if" up
  bridge vlan del dev "$host_if" vid 1 2>/dev/null || true
  bridge vlan add dev "$host_if" vid "$vid" pvid untagged
  ip -n "$ns" addr replace "$addr" dev "$ns_if"
  ip -n "$ns" link set "$ns_if" up
done
