#!/bin/sh
# Shared by the three laptops (bound as /pyite-init.sh): installs netmgr, the lab's stand-in for a laptop's
# network manager. Once wpa_supplicant reports wpa_state=COMPLETED, netmgr asks for an address by DHCP
# (udhcpc); when the laptop leaves the network or joins another SSID, it drops the old address. It logs
# what it does to /var/log/netmgr.log. Each laptop's own wireless settings are in its radios script.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
mkdir -p /etc/wpa_supplicant /run/wpa_supplicant
cat > /usr/local/bin/netmgr <<'NM'
#!/bin/sh
# netmgr: watch wlan0's Wi-Fi state; get an address by DHCP when joined, drop it when not.
log() { echo "$(date +%T) $*" >> /var/log/netmgr.log; }
last=
log "netmgr started; waiting for wpa_supplicant to join a network"
while :; do
  st=$(timeout 3 wpa_cli -i wlan0 status 2>/dev/null)
  state=$(echo "$st" | sed -n 's/^wpa_state=//p')
  net="$(echo "$st" | sed -n 's/^ssid=//p') $(echo "$st" | sed -n 's/^bssid=//p')"
  have=$(ip -4 -o addr show dev wlan0 | awk '{print $4}')
  if [ "$state" = COMPLETED ]; then
    if [ "$net" != "$last" ] && [ -n "$have" ]; then ip -4 addr flush dev wlan0; have=; fi
    last=$net
    if [ -z "$have" ]; then
      log "joined $net; asking for an address (DHCP)"
      if timeout 12 udhcpc -i wlan0 -n -q -t 3 -T 2 -x hostname:"$(hostname)" >/dev/null 2>&1; then
        log "address $(ip -4 -o addr show dev wlan0 | awk '{print $4}')"
      else
        log "no DHCP answer"
      fi
    fi
  else
    if [ -n "$have" ]; then log "left the network ($state); dropping $have"; ip -4 addr flush dev wlan0; fi
    last=
  fi
  sleep 3
done
NM
chmod +x /usr/local/bin/netmgr
