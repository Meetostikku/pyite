#!/usr/bin/env bash
# Task 4: a LoadBalancer Service for hello on rack 1's LAN (pool rack1-lan), announced over L2: the rack 1 node
# that holds its lease answers ARP for 192.168.1.200 on eth1.
set -euo pipefail
# The lab sets up Cilium and the applications in the background after the nodes register: wait for it first.
for _ in $(seq 1 240); do [ -f /var/lib/rancher/k3s/pyite-setup.done ] && break; sleep 2; done
# not done after 8 minutes: say so with the end of its log, before the 10-minute limit on a solution
[ -f /var/lib/rancher/k3s/pyite-setup.done ] || { echo "setup not finished after 8 min; /var/log/pyite-setup.log ends:" >&2; tail -40 /var/log/pyite-setup.log >&2; exit 1; }
kubectl apply -f - >/dev/null <<'Y'
apiVersion: cilium.io/v2
kind: CiliumLoadBalancerIPPool
metadata: {name: rack1-lan}
spec:
  blocks: [{start: 192.168.1.200, stop: 192.168.1.207}]
  serviceSelector:
    matchLabels: {io.kubernetes.service.namespace: infra, pyite.io/edge: lan}
---
apiVersion: v1
kind: Service
metadata: {name: hello-lan, namespace: infra, labels: {pyite.io/edge: lan}}
spec:
  type: LoadBalancer
  selector: {app: hello}
  ports: [{name: http, port: 80, targetPort: 3000}]
---
apiVersion: cilium.io/v2alpha1
kind: CiliumL2AnnouncementPolicy
metadata: {name: rack1-lan}
spec:
  serviceSelector: {matchLabels: {pyite.io/edge: lan}}
  nodeSelector:
    matchExpressions:
      - {key: topology.kubernetes.io/zone, operator: In, values: [rack1]}
      - {key: pyite.io/l2-drain, operator: DoesNotExist}
  interfaces: ["^eth1$"]
  loadBalancerIPs: true
Y
# the lease is claimed a few seconds after the policy selects the Service
for _ in $(seq 1 60); do kubectl -n kube-system get lease cilium-l2announce-infra.hello-lan >/dev/null 2>&1 && break; sleep 2; done
