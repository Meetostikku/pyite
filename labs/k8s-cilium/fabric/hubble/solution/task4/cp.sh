#!/usr/bin/env bash
# Task 4 is read in the Hubble UI page: nothing to change on the nodes. Wait until the UI's pod is Ready.
kubectl -n kube-system wait --for=condition=Ready pod -l k8s-app=hubble-ui --timeout=120s >/dev/null 2>&1 || true
