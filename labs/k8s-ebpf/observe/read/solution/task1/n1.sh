#!/usr/bin/env bash
# Task 1: client's eth0 is one end of a veth pair; its iflink is the other end's interface index on n1. The
# program on that lxc interface's ingress (tcx) handles everything client sends.
set -euo pipefail
i=$(kubectl -n web exec client -- cat /sys/class/net/eth0/iflink)
d=$(ip -o link | awk -F': ' -v i="$i" '$1==i {split($2, a, "@"); print a[1]}')
bpftool -j net show dev "$d" | jq -r '.. | objects | select(.name? == "cil_from_container") | (.prog_id // .id)' | head -1 >/root/ebpf/veth-prog-id
