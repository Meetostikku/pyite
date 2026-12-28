#!/usr/bin/env bash
# Task 2: the platform team's server block was under a key no import line matches (corp.conf); k3s imports
# *.server keys as server blocks. The whole ConfigMap again, with Task 1's log.override, then a restart.
set -euo pipefail
# `labctl start --solved` runs this right after deploy: wait for the start script's setup (up to 8 minutes).
for _ in $(seq 1 240); do [ -f /var/lib/rancher/k3s/pyite-setup.done ] && break; sleep 2; done
[ -f /var/lib/rancher/k3s/pyite-setup.done ] || { echo "setup not finished after 8 min; /var/log/pyite-setup.log ends:" >&2; tail -40 /var/log/pyite-setup.log >&2; exit 1; }
kubectl apply -f - <<'Y'
apiVersion: v1
kind: ConfigMap
metadata: {name: coredns-custom, namespace: kube-system}
data:
  log.override: |
    log
  corp.server: |
    corp.example:53 {
        errors
        cache 30
        forward . 192.168.1.54
    }
Y
kubectl -n kube-system rollout restart deploy/coredns
kubectl -n kube-system rollout status deploy/coredns --timeout=120s
