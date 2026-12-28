#!/bin/sh
# Move laptop1 to WPA3-SAE with mandatory Protected Management Frames (ieee80211w=2) and reconnect.
cat > /etc/wpa-staff.conf <<'C'
ctrl_interface=/run/wpa
network={
 ssid="pyite-staff"
 key_mgmt=SAE
 ieee80211w=2
 psk="summer2024"
}
C
wpa_cli -p /run/wpa reconfigure >/dev/null 2>&1
i=0; while [ $i -lt 20 ]; do
  [ "$(wpa_cli -p /run/wpa status 2>/dev/null | sed -n 's/^wpa_state=//p')" = COMPLETED ] &&
    { timeout 15 udhcpc -i wlan0 -n -q >/dev/null 2>&1; break; }
  sleep 1; i=$((i+1)); done
