#!/bin/sh
# laptop3: an older office laptop. Its Wi-Fi driver and supplicant speak WPA2 only (no SAE, no PMF),
# so its network block can only use WPA-PSK. It was set up for pyite-devices before the upgrade.
cat > /etc/wpa_supplicant/wpa.conf <<'CONF'
ctrl_interface=/run/wpa_supplicant
network={
  ssid="pyite-devices"
  key_mgmt=WPA-PSK
  psk="devices-lab-pass"
  ieee80211w=0
}
CONF
ip link set wlan0 up
# wpa_supplicant's messages go to /var/log/wpa_supplicant.log (-t adds a time stamp to each line).
wpa_supplicant -t -i wlan0 -D nl80211 -c /etc/wpa_supplicant/wpa.conf >> /var/log/wpa_supplicant.log 2>&1 </dev/null &
nohup /usr/local/bin/netmgr >/dev/null 2>&1 </dev/null &
