#!/bin/sh
# Start lldpd alongside FRR. Hostname is advertised as the LLDP system name.
lldpd -I '*,!eth0,!lo' -M 4 >/dev/null 2>&1 || true
/usr/lib/frr/pyite-evpn-mh.sh >/dev/null 2>&1 &   # EVPN multihoming data-plane gaps (idle without VXLAN)
exec /usr/lib/frr/docker-start
