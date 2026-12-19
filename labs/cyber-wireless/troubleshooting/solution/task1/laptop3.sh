#!/bin/sh
# Ticket 1: point laptop3 at the legacy SSID, then have wpa_supplicant read its file again.
cat > /etc/wpa_supplicant/wpa.conf <<'CONF'
ctrl_interface=/run/wpa_supplicant
network={
  ssid="pyite-legacy"
  key_mgmt=WPA-PSK
  psk="legacy-lab-pass-2026"
  ieee80211w=0
}
CONF
timeout 5 wpa_cli -i wlan0 reconfigure
