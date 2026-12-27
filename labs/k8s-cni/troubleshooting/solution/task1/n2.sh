#!/usr/bin/env bash
# Ticket 1: every pod on n2 stayed ContainerCreating: the configuration list chains portmap after bridge, and
# containerd couldn't find portmap in /opt/cni/bin (only bridge, host-local and loopback were installed from
# the staging folder). Install it; the kubelet retries the sandboxes on its own.
set -euo pipefail
for _ in $(seq 1 60); do [ -x /opt/cni/staged/portmap ] && break; sleep 2; done
cp /opt/cni/staged/portmap /opt/cni/bin/portmap
