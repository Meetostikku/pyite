#!/usr/bin/env bash
# Task 5: a small DNS server for the zone corp.example on client (192.168.20.100), answering
# app.corp.example with client's own address. It logs each query to /var/log/dnsmasq-corp.log.
set -euo pipefail
cat > /etc/dnsmasq-corp.conf <<'CONF'
# DNS only, for corp.example; no upstream servers, no /etc/hosts
listen-address=192.168.20.100
bind-interfaces
no-resolv
no-hosts
local=/corp.example/
host-record=app.corp.example,192.168.20.100
log-queries
log-facility=/var/log/dnsmasq-corp.log
CONF
pkill -f 'dnsmasq --conf-file=/etc/dnsmasq-corp.conf' || true
for _ in $(seq 50); do pgrep -f 'dnsmasq --conf-file=/etc/dnsmasq-corp.conf' >/dev/null || break; sleep 0.2; done
dnsmasq --conf-file=/etc/dnsmasq-corp.conf
