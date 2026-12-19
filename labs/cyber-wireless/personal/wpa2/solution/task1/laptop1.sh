#!/bin/sh
# laptop1 learns the new passphrase and reconnects.
sed -i 's/ psk=".*"/ psk="correcthorsebatterystaple7Q"/' /etc/wpa-staff.conf
wpa_cli -p /run/wpa reconfigure >/dev/null 2>&1
i=0; while [ $i -lt 20 ]; do
  [ "$(wpa_cli -p /run/wpa status 2>/dev/null | sed -n 's/^wpa_state=//p')" = COMPLETED ] &&
    { timeout 15 udhcpc -i wlan0 -n -q >/dev/null 2>&1; break; }
  sleep 1; i=$((i+1)); done
