#!/usr/bin/env bash
# Task 4 (on lab): dnsmasq as the storage LAN's DHCP server, .150-.159, leases of 10 minutes, no DNS.
set -euo pipefail
mkdir -p /var/lib/misc
if ! pgrep -f "dhcp-leasefile=/var/lib/misc/dnsmasq.leases" >/dev/null; then
  dnsmasq --port=0 --interface=eth2 --bind-interfaces --dhcp-range=192.168.30.150,192.168.30.159,255.255.255.0,10m \
    --dhcp-leasefile=/var/lib/misc/dnsmasq.leases --log-dhcp --log-facility=/var/log/dnsmasq.log </dev/null
fi
