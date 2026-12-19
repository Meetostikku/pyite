#!/bin/sh
# Guest Wi-Fi on wlan0: an OPEN network bridged to br-guest. At the start of the guest lab there is no
# client isolation and no gateway firewall; the guest lab's solution adds both.
cat > /etc/hostapd-guest.conf <<'C'
interface=wlan0
bridge=br-guest
driver=nl80211
ssid=pyite-guest
hw_mode=g
channel=11
C
hostapd -B /etc/hostapd-guest.conf
