#!/bin/sh
# laptop1 joins the staff Wi-Fi (WPA2-PSK) and asks for an address over the bridged AP with DHCP.
sysctl -qw net.ipv6.conf.all.disable_ipv6=1 2>/dev/null
mkdir -p /run/wpa
cat > /etc/wpa-staff.conf <<'C'
ctrl_interface=/run/wpa
network={
 ssid="pyite-staff"
 psk="summer2024"
}
C
ip link set wlan0 up
wpa_supplicant -B -i wlan0 -D nl80211 -c /etc/wpa-staff.conf
# once associated, pull a DHCP lease (bounded; never waits forever)
( i=0; while [ $i -lt 25 ]; do
    [ "$(wpa_cli -p /run/wpa status 2>/dev/null | sed -n 's/^wpa_state=//p')" = COMPLETED ] &&
      { timeout 15 udhcpc -i wlan0 -n -q -x hostname:laptop1 >/dev/null 2>&1; break; }
    sleep 1; i=$((i+1)); done ) &
