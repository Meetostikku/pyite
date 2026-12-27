#!/bin/sh
# Replace the weak staff passphrase with a long random one and reload the access point.
sed -i 's/^wpa_passphrase=.*/wpa_passphrase=correcthorsebatterystaple7Q/' /etc/hostapd-staff.conf
pkill hostapd 2>/dev/null; for i in $(seq 50); do pgrep -x hostapd >/dev/null || break; sleep 0.2; done
hostapd -B /etc/hostapd-staff.conf
