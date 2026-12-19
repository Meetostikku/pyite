#!/bin/sh
# Reconnect tablet after the guest AP reloaded, and renew its lease.
wpa_cli -p /run/wpa reconnect >/dev/null 2>&1
i=0; while [ $i -lt 20 ]; do
  [ "$(wpa_cli -p /run/wpa status 2>/dev/null | sed -n 's/^wpa_state=//p')" = COMPLETED ] &&
    { timeout 15 udhcpc -i wlan0 -n -q -x hostname:tablet >/dev/null 2>&1; break; }
  sleep 1; i=$((i+1)); done
