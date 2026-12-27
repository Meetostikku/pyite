#!/usr/bin/env bash
# Task 3: Service web's backends as Cilium's load-balancing maps hold them (cilium-dbg reads the same maps).
set -euo pipefail
c=$(kubectl -n web get svc web -o jsonpath='{.spec.clusterIP}')
cilium-dbg bpf lb list | grep -A3 "^$c:80/TCP" | grep -oE '10\.42\.[0-9]+\.[0-9]+:8080' | cut -d: -f1 | sort -u >/root/ebpf/web-backends
