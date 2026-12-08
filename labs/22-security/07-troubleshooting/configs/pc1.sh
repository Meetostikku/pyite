# pc1: a staff laptop. Its 802.1X supplicant (alice, PEAP) starts at boot.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip link set eth1 down; ip link set eth1 address 02:00:00:00:00:10 mtu 1500; ip link set eth1 up
ip addr add 192.168.10.10/24 dev eth1
ip route del default dev eth0 2>/dev/null || true
ip route add default via 192.168.10.1
mkdir -p /etc/wpa_supplicant /etc/ssl/lab
# The lab's own certificate authority, made for this lab only (test value, not trusted anywhere else)
cat > /etc/ssl/lab/ca.pem <<'PEM'
-----BEGIN CERTIFICATE-----
MIIBejCCASCgAwIBAgIUQpY0pnMqSQvBBy0H7J3OS4EqlBMwCgYIKoZIzj0EAwIw
IzEhMB8GA1UEAwwYUFlJVEUgbGFiIENBICh0ZXN0IG9ubHkpMB4XDTI2MTIwNzA0
MjY1NVoXDTQ2MTIwMjA0MjY1NVowIzEhMB8GA1UEAwwYUFlJVEUgbGFiIENBICh0
ZXN0IG9ubHkpMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE4LEqTPFjI06HHvtS
kNN7nAg+l1r2szWtcG2g0kuFCwC9KaGZ2Yig+pBp+5Ogt5LPh222SxaZv2y1qD1n
5TcF0qMyMDAwHQYDVR0OBBYEFLTsWQS826USc/yUlm1l4h1M+qdvMA8GA1UdEwEB
/wQFMAMBAf8wCgYIKoZIzj0EAwIDSAAwRQIgHVMAriKipcP289nW3/PP2KKSq8Z0
hqG5qfe3fl2TKPECIQD137o1QcEu7ynoo+MKrkJ61FD1ZBYznB9LaBJ05SuYdg==
-----END CERTIFICATE-----
PEM
# Lab-local test credentials: never a real password
cat > /etc/wpa_supplicant/wired.conf <<'CONF'
ctrl_interface=/var/run/wpa_supplicant
ap_scan=0
network={
  key_mgmt=IEEE8021X
  eap=PEAP
  identity="alice"
  password="alice-lab-pass"
  ca_cert="/etc/ssl/lab/ca.pem"
  domain_match="radius.lab"
  phase2="auth=MSCHAPV2"
  eapol_flags=0
}
CONF
wpa_supplicant -B -D wired -i eth1 -c /etc/wpa_supplicant/wired.conf
