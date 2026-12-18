#!/usr/bin/env bash
set -euo pipefail
ip netns add ns1 2>/dev/null || true
ip netns add ns2 2>/dev/null || true
ip -n ns1 link set lo up
ip -n ns2 link set lo up
