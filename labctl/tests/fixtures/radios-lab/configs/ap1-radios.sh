#!/bin/sh
# WPA2-Personal access point on wlan0 (fixture; run by labctl once the radios are in)
cat > /tmp/hostapd.conf <<'C'
interface=wlan0
driver=nl80211
ssid=pyite-fixture
hw_mode=g
channel=6
wpa=2
wpa_key_mgmt=WPA-PSK
rsn_pairwise=CCMP
wpa_passphrase=fixture-pass
C
hostapd -B /tmp/hostapd.conf
