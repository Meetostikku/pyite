#!/usr/bin/env bash
# Ticket 1: reports-from-web selected no pod (app=report); select the reports pod.
set -euo pipefail
kubectl patch networkpolicy reports-from-web -n shop --type merge -p '{"spec":{"podSelector":{"matchLabels":{"app":"reports"}}}}' >/dev/null
sleep 3
