#!/bin/sh
# isp1, isp2: the providers. Not Copperleaf's: no address on the ops LAN, no login for Copperleaf. lldpd runs on their
# side of the circuit (the image starts it), with the interface name as port ID, so the edges hear them.
for i in $(seq 20); do lldpcli configure lldp portidsubtype ifname >/dev/null 2>&1 && break; sleep 0.5; done
ip route del default dev eth0 2>/dev/null
true
