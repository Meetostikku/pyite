#!/usr/bin/env bash
# Ticket 3: w2's own firewall dropped forwarded connections to pods from outside the pod network, which is
# what a NodePort connection is after kube-proxy's DNAT. Let connections kube-proxy translated through.
set -euo pipefail
nft -f - <<'N'
table inet hostfw
delete table inet hostfw
table inet hostfw {
	chain forward {
		type filter hook forward priority filter - 5; policy accept;
		ip saddr 10.42.0.0/16 accept comment "from pods"
		ip daddr 10.42.0.0/16 ct state established,related accept comment "replies to pods"
		ct status dnat accept comment "Service traffic kube-proxy translated (NodePorts)"
		ip daddr 10.42.0.0/16 counter drop comment "pods are reached from the cluster only"
	}
}
N
