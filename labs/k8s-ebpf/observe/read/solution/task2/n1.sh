#!/usr/bin/env bash
# Task 2: Cilium's socket load balancer is attached to the cgroup, not to a device: bpftool cgroup tree lists it.
set -euo pipefail
bpftool -j cgroup tree /sys/fs/cgroup | jq -r '.. | objects | select(.name? == "cil_sock4_connect") | .id' | head -1 >/root/ebpf/connect4-prog-id
