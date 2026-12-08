#!/usr/bin/env bash
# Task 2: an address pool, a BGP advertisement for it, and Service web-lb of type LoadBalancer.
set -euo pipefail
kubectl apply -f - <<'YAML'
apiVersion: metallb.io/v1beta1
kind: IPAddressPool
metadata:
  name: public
  namespace: metallb-system
spec:
  addresses: [198.51.100.10-198.51.100.19]
---
apiVersion: metallb.io/v1beta1
kind: BGPAdvertisement
metadata:
  name: public
  namespace: metallb-system
spec:
  ipAddressPools: [public]
---
apiVersion: v1
kind: Service
metadata:
  name: web-lb
  annotations:
    metallb.universe.tf/loadBalancerIPs: 198.51.100.10
spec:
  type: LoadBalancer
  selector: {app: web}
  ports:
    - {port: 80, targetPort: 80, protocol: TCP}
YAML
