#!/usr/bin/env bash
# Ticket 2: the XDP filter's drop_ports map (16 entries at most) was full of last year's UDP 7000-7015, so
# adding TCP 8082 failed, and the wrapper hid the error. Remove the retired entries, then add TCP 8082.
set -euo pipefail
for p in $(seq 7000 7015); do
  bpftool map delete pinned /sys/fs/bpf/xdp/maps/drop_ports key 17 0 $((p >> 8)) $((p & 255)) 2>/dev/null || true
done
bpftool map update pinned /sys/fs/bpf/xdp/maps/drop_ports key 6 0 $((8082 >> 8)) $((8082 & 255)) value 1
