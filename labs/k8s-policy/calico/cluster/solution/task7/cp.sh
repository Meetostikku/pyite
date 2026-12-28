#!/usr/bin/env bash
# Task 7: a host endpoint for w1's eth1; only cp may read TCP 9100, everything else to and from w1 stays allowed.
set -euo pipefail
calicoctl apply -f - >/dev/null <<'Y'
apiVersion: projectcalico.org/v3
kind: HostEndpoint
metadata: {name: w1-eth1, labels: {host-role: worker}}
spec:
  node: w1
  interfaceName: eth1
  expectedIPs: [192.168.1.11]
---
apiVersion: projectcalico.org/v3
kind: GlobalNetworkPolicy
metadata: {name: node-stats-from-cp}
spec:
  order: 100
  selector: host-role == 'worker'
  types: [Ingress, Egress]
  ingress:
    - action: Allow
      protocol: TCP
      source: {nets: [192.168.1.10/32]}
      destination: {ports: [9100]}
    - action: Deny
      protocol: TCP
      destination: {ports: [9100]}
    - action: Allow
  egress:
    - action: Allow
Y
sleep 5
