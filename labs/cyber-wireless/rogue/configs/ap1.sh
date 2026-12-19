#!/bin/sh
# ap1: the authorised corporate access point. SSID pyite-corp, WPA2-PSK. Its BSSID is the MAC the
# platform assigns to wlan0 (read it at run time; do not hard-code it). The radio does not exist yet
# at this point, so hostapd is started later from /pyite-radios.sh (radio_init).
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip link set eth1 up 2>/dev/null || true
mkdir -p /etc/hostapd
cat > /etc/hostapd/ap1.conf <<'CONF'
interface=wlan0
driver=nl80211
ssid=pyite-corp
hw_mode=g
channel=6
wpa=2
wpa_key_mgmt=WPA-PSK
wpa_passphrase=corp-lab-pass
rsn_pairwise=CCMP
ieee80211w=1
ctrl_interface=/var/run/hostapd
CONF
