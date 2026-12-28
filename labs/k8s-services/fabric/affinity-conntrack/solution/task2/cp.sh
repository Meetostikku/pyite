#!/usr/bin/env bash
# Task 2: a UDP Service echo on 10.43.100.53 port 9000, answered by two pods on cp and w2 (none on w1).
set -euo pipefail
kubectl apply -f - >/dev/null <<'YAML'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: echo
spec:
  replicas: 2
  selector:
    matchLabels: {app: echo}
  template:
    metadata:
      labels: {app: echo}
    spec:
      terminationGracePeriodSeconds: 0
      affinity:
        nodeAffinity:
          requiredDuringSchedulingIgnoredDuringExecution:
            nodeSelectorTerms:
              - matchExpressions: [{key: kubernetes.io/hostname, operator: NotIn, values: [w1]}]
      topologySpreadConstraints:
        - {maxSkew: 1, topologyKey: kubernetes.io/hostname, whenUnsatisfiable: DoNotSchedule, labelSelector: {matchLabels: {app: echo}}}
      containers:
        - name: echo
          image: busybox:1.36.1
          # one datagram in, the pod's name back; nc answers one peer, so the loop starts it again
          command: ["sh", "-c", "while true; do nc -lu -p 9000 -e hostname; done"]
---
apiVersion: v1
kind: Service
metadata:
  name: echo
spec:
  clusterIP: 10.43.100.53
  selector: {app: echo}
  ports:
    - {name: echo, port: 9000, targetPort: 9000, protocol: UDP}
YAML
kubectl rollout status deployment/echo --timeout=120s >/dev/null
