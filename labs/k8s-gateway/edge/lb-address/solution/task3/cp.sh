#!/usr/bin/env bash
# Task 3: Cilium's BGP control plane - each rack's nodes peer with their own leaf in AS 64512 and announce the
# Gateway's address.
set -euo pipefail
# The lab sets up Cilium and the applications in the background after the nodes register: wait for it first.
for _ in $(seq 1 240); do [ -f /var/lib/rancher/k3s/pyite-setup.done ] && break; sleep 2; done
# not done after 8 minutes: say so with the end of its log, before the 10-minute limit on a solution
[ -f /var/lib/rancher/k3s/pyite-setup.done ] || { echo "setup not finished after 8 min; /var/log/pyite-setup.log ends:" >&2; tail -40 /var/log/pyite-setup.log >&2; exit 1; }
kubectl apply -f - >/dev/null <<'Y'
apiVersion: cilium.io/v2
kind: CiliumBGPClusterConfig
metadata: {name: rack1}
spec:
  nodeSelector: {matchLabels: {topology.kubernetes.io/zone: rack1}}
  bgpInstances:
    - name: as64512
      localASN: 64512
      peers:
        - {name: leaf1, peerASN: 65101, peerAddress: 192.168.1.1, peerConfigRef: {name: leaf}}
---
apiVersion: cilium.io/v2
kind: CiliumBGPClusterConfig
metadata: {name: rack2}
spec:
  nodeSelector: {matchLabels: {topology.kubernetes.io/zone: rack2}}
  bgpInstances:
    - name: as64512
      localASN: 64512
      peers:
        - {name: leaf2, peerASN: 65102, peerAddress: 192.168.2.1, peerConfigRef: {name: leaf}}
---
apiVersion: cilium.io/v2
kind: CiliumBGPPeerConfig
metadata: {name: leaf}
spec:
  families:
    - afi: ipv4
      safi: unicast
      advertisements: {matchLabels: {advertise: gateway}}
---
apiVersion: cilium.io/v2
kind: CiliumBGPAdvertisement
metadata: {name: gateway-vips, labels: {advertise: gateway}}
spec:
  advertisements:
    - advertisementType: Service
      service: {addresses: [LoadBalancerIP]}
      selector: {matchLabels: {pyite.io/edge: gateway}}
Y
