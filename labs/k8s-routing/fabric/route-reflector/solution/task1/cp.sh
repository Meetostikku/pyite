#!/usr/bin/env bash
# Task 1: remove the encap step's extra pools (vxlan, cross) and their pods, so only the default pool is left.
set -euo pipefail
kubectl delete pod va vb xa xb --ignore-not-found </dev/null >/dev/null
calicoctl delete ippool vxlan </dev/null >/dev/null
calicoctl delete ippool cross </dev/null >/dev/null
# Felix removes the released blocks' routes within seconds
for _ in $(seq 1 30); do
  [ "$(kubectl get blockaffinities.crd.projectcalico.org -o jsonpath='{.items[*].spec.cidr}' | grep -cE '10[.]4[45][.]')" = 0 ] && break
  sleep 2
done
