#!/bin/sh
# tablet joins the OPEN guest Wi-Fi and asks for an address by DHCP, announcing its hostname so the
# gateway gives it a predictable lease.
sysctl -qw net.ipv6.conf.all.disable_ipv6=1 2>/dev/null
mkdir -p /run/wpa
cat > /etc/wpa-guest.conf <<'C'
ctrl_interface=/run/wpa
network={
 ssid="pyite-guest"
 key_mgmt=NONE
}
C
ip link set wlan0 up
wpa_supplicant -B -i wlan0 -D nl80211 -c /etc/wpa-guest.conf
( i=0; while [ $i -lt 30 ]; do
    [ "$(wpa_cli -p /run/wpa status 2>/dev/null | sed -n 's/^wpa_state=//p')" = COMPLETED ] &&
      { timeout 15 udhcpc -i wlan0 -n -q -x hostname:tablet >/dev/null 2>&1; break; }
    sleep 1; i=$((i+1)); done ) &
