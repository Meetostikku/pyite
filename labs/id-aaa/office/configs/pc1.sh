# pc1: a desk laptop on sw1's port eth2, with an 802.1X supplicant (EAP-TTLS with PAP inside, so the RADIUS
# server can check the password against the directory with a bind). It signs in as carol (lab-only password).
# An address in each desk VLAN: which gateway answers tells which VLAN the port put pc1 in.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip link set eth1 down; ip link set eth1 address 02:00:00:00:00:10 mtu 1500; ip link set eth1 up
ip addr add 10.60.10.10/24 dev eth1; ip addr add 10.60.30.10/24 dev eth1
ip route del default dev eth0 2>/dev/null || true
mkdir -p /etc/wpa_supplicant /etc/ssl/lab
cat > /etc/wpa_supplicant/wired.conf <<'CONF'
ctrl_interface=/var/run/wpa_supplicant
ap_scan=0
network={
  key_mgmt=IEEE8021X
  eap=TTLS
  identity="carol"
  anonymous_identity="anonymous"
  password="Carol-2026"
  ca_cert="/etc/ssl/lab/ca.crt"
  domain_match="radius1.harbor.test"
  phase2="auth=PAP"
  eapol_flags=0
}
CONF
# the office CA, installed before the laptop was handed out (lab plumbing: fetched once over VLAN 10)
( ip route replace default via 10.60.10.1 src 10.60.10.10
  for i in $(seq 90); do curl -fs -o /etc/ssl/lab/ca.crt http://10.60.0.10/ca.crt && break; sleep 2; done
  for i in $(seq 20); do nc -w 2 10.60.1.2 8002 </dev/null 2>/dev/null && break; sleep 1; done
  ip route del default 2>/dev/null
  sleep 3
  wpa_supplicant -B -D wired -i eth1 -c /etc/wpa_supplicant/wired.conf ) >/dev/null 2>&1 &
true
