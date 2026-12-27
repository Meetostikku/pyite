#!/usr/bin/env bash
# Task 2: an IPv6 BGPPeer per rack, to the leaf's IPv6 address on the rack LAN. BIRD opens the sessions from each
# node's IPv6 address (IP6_AUTODETECTION_METHOD=interface=eth1) and announces the node's /122 blocks over them.
set -euo pipefail
calicoctl apply -f - >/dev/null <<'Y'
apiVersion: projectcalico.org/v3
kind: BGPPeer
metadata: {name: rack1-leaf-v6}
spec: {nodeSelector: "topology.kubernetes.io/zone == 'rack1'", peerIP: "2001:db8:1::1", asNumber: 65101}
---
apiVersion: projectcalico.org/v3
kind: BGPPeer
metadata: {name: rack2-leaf-v6}
spec: {nodeSelector: "topology.kubernetes.io/zone == 'rack2'", peerIP: "2001:db8:2::1", asNumber: 65102}
Y
sleep 20
