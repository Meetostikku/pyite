# sw1: an access switch. eth1 uplink to r1, eth2 pc1's desk port. Its management address is on br0.
# hostapd (the 802.1X authenticator) is configured for eth2 but not started.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1
ip link add br0 type bridge stp_state 0
ip link set br0 address 02:00:00:00:0b:01
for i in eth1 eth2; do ip link set $i mtu 1500; ip link set $i master br0; ip link set $i up; done
ip link set br0 up
ip addr add 192.168.10.2/24 dev br0
ip route del default dev eth0 2>/dev/null || true
ip route add default via 192.168.10.1
mkdir -p /etc/hostapd /var/log
# The RADIUS shared secrets are lab-local test values
cat > /etc/hostapd/sw1.conf <<'CONF'
interface=eth2
driver=wired
logger_stdout=-1
logger_stdout_level=1
ctrl_interface=/var/run/hostapd
ieee8021x=1
eapol_version=2
use_pae_group_addr=1
eap_reauth_period=3600
own_ip_addr=192.168.10.2
nas_identifier=sw1
auth_server_addr=192.168.20.10
auth_server_port=1812
auth_server_shared_secret=lab-radius-secret
# Dynamic Authorization (RFC 5176): accept Disconnect-Requests from the RADIUS server (lab-local secret)
radius_das_port=3799
radius_das_client=192.168.20.10 lab-das-secret
CONF
# hostapd authenticates; this script opens and closes the port when it says so
cat > /etc/hostapd/port-auth.sh <<'SH'
#!/bin/sh
# Called by hostapd_cli -a with: <interface> <event> <MAC address>
echo "$(date +%T) $*" >> /var/log/port-auth.log
case "$2" in
  AP-STA-CONNECTED)    bridge fdb replace "$3" dev "$1" master static ;;
  AP-STA-DISCONNECTED) bridge fdb del "$3" dev "$1" master 2>/dev/null ;;
esac
SH
chmod +x /etc/hostapd/port-auth.sh
