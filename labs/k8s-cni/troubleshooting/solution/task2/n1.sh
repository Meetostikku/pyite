#!/usr/bin/env bash
# Ticket 2: host-local on n1 handed out only 10.42.0.10-10.42.0.16, seven addresses for CoreDNS, probe and eight
# shop pods. Use the whole /24 (host-local keeps .1 for the bridge gateway).
set -euo pipefail
f=/etc/cni/net.d/10-podnet.conflist
jq '(.plugins[0].ipam.ranges[0][0]) |= {subnet}' $f >$f.new && mv $f.new $f
