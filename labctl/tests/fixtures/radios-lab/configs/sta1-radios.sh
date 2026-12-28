#!/bin/sh
# station joining the fixture AP (run by labctl once the radios are in)
mkdir -p /run/wpa
printf 'ctrl_interface=/run/wpa\nnetwork={\n ssid="pyite-fixture"\n psk="fixture-pass"\n}\n' > /tmp/wpa.conf
ip link set wlan0 up
wpa_supplicant -B -i wlan0 -c /tmp/wpa.conf
