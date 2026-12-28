#!/usr/bin/env bash
# Task 3 (the stage, on lab): a client network address on a dummy interface, and strict reverse-path filtering.
set -euo pipefail
ip link show client >/dev/null 2>&1 || ip link add client type dummy
ip addr replace 192.168.40.1/32 dev client
ip link set client up
sysctl -qw net.ipv4.conf.all.rp_filter=1
