#!/usr/bin/env bash
# Task 1: load the prebuilt XDP object with bpftool (libbpf), pin it, and attach the pinned program to eth1 in
# native mode (veth has a driver XDP hook). This image's iproute2 has no libbpf, so ip link can't load the
# object itself (its loader rejects the object's BTF), but it can attach a program that is already loaded.
set -euo pipefail
ip link set dev eth1 xdpdrv off 2>/dev/null || true
ip link set dev eth1 xdpgeneric off 2>/dev/null || true
rm -f /sys/fs/bpf/xdp_drop_9999
bpftool prog load /opt/pyite/ebpf/xdp_drop_9999.o /sys/fs/bpf/xdp_drop_9999 type xdp
ip link set dev eth1 xdpdrv pinned /sys/fs/bpf/xdp_drop_9999
