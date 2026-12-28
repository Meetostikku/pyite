#!/bin/sh
# Runs after the platform has created wlan0. Start the corporate AP in the background.
ip link set wlan0 up 2>/dev/null || true
(hostapd -dd /etc/hostapd/ap1.conf > /var/log/hostapd.log 2>&1 &)
