#!/bin/sh
# Staff Wi-Fi on wlan0, WPA2-Personal, bridged to the wired LAN (br-staff). The passphrase is weak on
# purpose: wifi-personal-wpa2 captures the handshake, cracks it, and replaces it with a strong one.
cat > /etc/hostapd-staff.conf <<'C'
interface=wlan0
bridge=br-staff
driver=nl80211
ssid=pyite-staff
hw_mode=g
channel=6
wpa=2
wpa_key_mgmt=WPA-PSK
rsn_pairwise=CCMP
wpa_passphrase=summer2024
C
hostapd -B /etc/hostapd-staff.conf
