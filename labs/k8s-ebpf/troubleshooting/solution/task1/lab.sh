#!/usr/bin/env bash
# Ticket 1: the UDP 9999 filter was attached to eth1's egress, so it filtered what lab sends, not what it
# receives. Move it to tcx ingress.
set -euo pipefail
bpftool net detach tcx_egress dev eth1 2>/dev/null || true
bpftool -j net show dev eth1 | jq -e '.. | objects | select(.name? == "pyite_tc" and .kind? == "tcx/ingress")' >/dev/null ||
  bpftool net attach tcx_ingress pinned /sys/fs/bpf/tc/pyite_tc dev eth1
