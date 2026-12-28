#!/usr/bin/env bash
# Task 3: from ovn-trace of a ping from a to b, the cluster router's port the packet leaves cp's zone by, and its next hop.
set -euo pipefail
mkdir -p /root/answers
touch /root/answers/ovn
sed -i '/^router_out=/d; /^next_hop=/d' /root/answers/ovn
printf 'router_out=rtots-cp\nnext_hop=100.88.0.3\n' >>/root/answers/ovn
