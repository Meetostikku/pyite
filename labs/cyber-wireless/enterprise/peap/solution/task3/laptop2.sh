#!/bin/sh
# Task 3: start bob's supplicant; RADIUS puts him in VLAN 20.
pkill -x wpa_supplicant 2>/dev/null; for i in $(seq 50); do pgrep -x wpa_supplicant >/dev/null || break; sleep 0.2; done
ip link set wlan0 up 2>/dev/null || true
wpa_supplicant -B -i wlan0 -c /etc/wpa_supplicant/wpa.conf
sleep 6
ip addr add 192.168.20.10/24 dev wlan0 2>/dev/null || true
ip route replace default via 192.168.20.1
