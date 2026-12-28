#!/bin/sh
# Task 2: start alice's supplicant. It associates to pyite-ent and runs PEAP against the server.
pkill -x wpa_supplicant 2>/dev/null; for i in $(seq 50); do pgrep -x wpa_supplicant >/dev/null || break; sleep 0.2; done
ip link set wlan0 up 2>/dev/null || true
wpa_supplicant -B -i wlan0 -c /etc/wpa_supplicant/wpa.conf
