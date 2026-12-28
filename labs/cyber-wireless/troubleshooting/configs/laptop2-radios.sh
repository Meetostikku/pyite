#!/bin/sh
# laptop2: an office device on pyite-devices, WPA3-Personal (SAE) with protected management frames.
cat > /etc/wpa_supplicant/wpa.conf <<'CONF'
ctrl_interface=/run/wpa_supplicant
sae_pwe=2
network={
  ssid="pyite-devices"
  key_mgmt=SAE
  sae_password="devices-lab-pass"
  ieee80211w=2
}
CONF
ip link set wlan0 up
# wpa_supplicant's messages go to /var/log/wpa_supplicant.log (-t adds a time stamp to each line).
wpa_supplicant -t -i wlan0 -D nl80211 -c /etc/wpa_supplicant/wpa.conf >> /var/log/wpa_supplicant.log 2>&1 </dev/null &
nohup /usr/local/bin/netmgr >/dev/null 2>&1 </dev/null &
