# Task 2: pc1 logs in with carol's certificate (EAP-TLS); dave's is there but disabled
# pc1 needs its port open (its EAP-TTLS login) to fetch the files. If sw1 has failed over to radius2, the TTLS
# profile, which trusts only radius1's name, can't log in: let it trust either server, as below for TLS.
up() { for i in $(seq ${1:-1}); do
  gw=10.60.10.1; ping -c1 -W1 $gw >/dev/null 2>&1 && return 0
  gw=10.60.30.1; ping -c1 -W1 $gw >/dev/null 2>&1 && return 0
done; return 1; }
if ! up 5; then
  sed -i 's/^\(\s*\)domain_match="radius1.harbor.test"/\1domain_suffix_match="harbor.test"/' /etc/wpa_supplicant/wired.conf
  wpa_cli -i eth1 terminate </dev/null; sleep 1
  wpa_supplicant -B -D wired -i eth1 -c /etc/wpa_supplicant/wired.conf
  up 30
fi
ip route replace 10.60.0.0/24 via $gw
for f in carol.key carol.crt dave.key dave.crt; do
  for i in 1 2 3 4 5; do curl -fsS -o /etc/ssl/lab/$f http://10.60.0.10:8001/pc1/$f && break; sleep 2; done
  [ -s /etc/ssl/lab/$f ] || echo "pc1: could not fetch $f"
done
ip route del 10.60.0.0/24
chmod 600 /etc/ssl/lab/*.key
cat > /etc/wpa_supplicant/tls.conf <<'CONF'
ctrl_interface=/var/run/wpa_supplicant
ap_scan=0
network={
  key_mgmt=IEEE8021X
  eap=TLS
  identity="carol"
  ca_cert="/etc/ssl/lab/ca.crt"
  domain_suffix_match="harbor.test"
  client_cert="/etc/ssl/lab/carol.crt"
  private_key="/etc/ssl/lab/carol.key"
  eapol_flags=0
}
network={
  key_mgmt=IEEE8021X
  eap=TLS
  identity="dave"
  ca_cert="/etc/ssl/lab/ca.crt"
  domain_suffix_match="harbor.test"
  client_cert="/etc/ssl/lab/dave.crt"
  private_key="/etc/ssl/lab/dave.key"
  eapol_flags=0
  disabled=1
}
CONF
wpa_cli -i eth1 terminate </dev/null; sleep 1
wpa_supplicant -B -D wired -i eth1 -c /etc/wpa_supplicant/tls.conf
sleep 8
