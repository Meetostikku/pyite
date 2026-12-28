#!/bin/sh
# Task 3: re-associate alice so she lands in her RADIUS VLAN (10), then take a staff address.
# (Production would use DHCP per VLAN; this lab addresses statically to keep the focus on 802.1X.)
wpa_cli -i wlan0 reassociate 2>/dev/null; sleep 6
ip addr add 192.168.10.10/24 dev wlan0 2>/dev/null || true
ip route replace default via 192.168.10.1
