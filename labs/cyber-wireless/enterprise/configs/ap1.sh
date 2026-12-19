#!/bin/sh
# ap1: the access point and 802.1X authenticator. eth1 is the trunk uplink to sw1; wlan0 is the radio
# the platform attaches after deploy. Starting state: the uplink and the hostapd config directory are
# ready, but hostapd is NOT running and the SSID is not on the air. The peap lab starts it.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1
ip link set eth1 up
# ap1 reaches the RADIUS server on the management/server VLAN (30) over the trunk uplink.
ip link add link eth1 name eth1.30 type vlan id 30 2>/dev/null || true
ip link set eth1.30 up
ip addr add 192.168.30.30/24 dev eth1.30
ip route del default dev eth0 2>/dev/null || true
mkdir -p /etc/hostapd /var/log

# The RADIUS secret below is a lab-local test value, not a real one.
# wpa_key_mgmt starts as WPA-PSK (a personal network) so the enterprise authenticator is the thing the
# learner turns on. driver=nl80211 drives the hwsim radio (measured in the wireless trial).
cat > /etc/hostapd/ap1.conf <<'CONF'
interface=wlan0
driver=nl80211
ssid=pyite-ent
hw_mode=g
channel=6
wpa=2
wpa_key_mgmt=WPA-PSK
wpa_passphrase=placeholder-not-used
rsn_pairwise=CCMP
ieee80211w=1
logger_stdout=-1
logger_stdout_level=1
ctrl_interface=/var/run/hostapd
CONF
