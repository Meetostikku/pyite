#!/bin/sh
# isp1 and isp2: the providers. No ops LAN (they aren't Copperleaf's) and nothing to page about: their side only.
ip route del default dev eth0 2>/dev/null
true
