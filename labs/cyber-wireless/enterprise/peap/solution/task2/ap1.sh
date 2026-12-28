#!/bin/sh
# Task 2: make ap1 a WPA2-Enterprise authenticator that asks the RADIUS server, and put the SSID on air.
cat > /etc/hostapd/ap1.conf <<'CONF'
interface=wlan0
driver=nl80211
ssid=pyite-ent
hw_mode=g
channel=6
wpa=2
wpa_key_mgmt=WPA-EAP
rsn_pairwise=CCMP
ieee80211w=1
ieee8021x=1
auth_server_addr=192.168.30.10
auth_server_port=1812
auth_server_shared_secret=lab-radius-secret
own_ip_addr=192.168.30.30
nas_identifier=ap1
logger_stdout=-1
logger_stdout_level=1
ctrl_interface=/var/run/hostapd
CONF
pkill -x hostapd 2>/dev/null; for i in $(seq 50); do pgrep -x hostapd >/dev/null || break; sleep 0.2; done
(hostapd -dd /etc/hostapd/ap1.conf > /var/log/hostapd.log 2>&1 &)
sleep 2
