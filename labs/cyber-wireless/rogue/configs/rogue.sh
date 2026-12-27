#!/bin/sh
# rogue: an open access point someone plugged into a wall port. wlan0 broadcasts free-wifi; eth1 is
# wired into sw1, so the open SSID bridges onto the corporate LAN. Started by its attack test.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip link set eth1 up 2>/dev/null || true
mkdir -p /opt
cat > /opt/rogue.conf <<'CONF'
interface=wlan0
driver=nl80211
ssid=free-wifi
hw_mode=g
channel=1
bridge=br0
ctrl_interface=/var/run/hostapd
CONF
cat > /opt/run-rogue.sh <<'RUN'
#!/bin/sh
ip link add br0 type bridge 2>/dev/null || true
ip link set eth1 master br0 2>/dev/null || true
ip link set eth1 up; ip link set br0 up
pkill -x hostapd 2>/dev/null; for i in $(seq 50); do pgrep -x hostapd >/dev/null || break; sleep 0.2; done
ip link set wlan0 up 2>/dev/null || true
(hostapd -dd /opt/rogue.conf > /var/log/rogue.log 2>&1 &)
sleep 2; echo "rogue AP on the air: free-wifi (OPEN) on channel 1, bridged onto the LAN"
RUN
chmod +x /opt/run-rogue.sh
