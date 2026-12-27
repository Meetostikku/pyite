#!/bin/sh
# Move the staff AP to WPA3-Personal: SAE only, with mandatory Protected Management Frames, then
# reload. SAE-only locks out clients that can only do WPA2 (see the workbook's transition-mode note).
cat > /etc/hostapd-staff.conf <<'C'
interface=wlan0
bridge=br-staff
driver=nl80211
ssid=pyite-staff
hw_mode=g
channel=6
wpa=2
wpa_key_mgmt=SAE
rsn_pairwise=CCMP
ieee80211w=2
sae_password=summer2024
C
pkill hostapd 2>/dev/null; for i in $(seq 50); do pgrep -x hostapd >/dev/null || break; sleep 0.2; done
hostapd -B /etc/hostapd-staff.conf
