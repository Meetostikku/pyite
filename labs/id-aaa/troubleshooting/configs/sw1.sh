# sw1: the desk switch, a Linux bridge with VLANs. eth1 is the uplink to r1 (management untagged, desk VLANs 10
# and 30 tagged), eth2 is pc1's desk port. hostapd is its 802.1X authenticator; a local FreeRADIUS proxy carries its RADIUS to radius1, then radius2, over TLS (RadSec).
# The port opens only after an Access-Accept, in the VLAN the Accept names (Tunnel-Private-Group-Id, RFC 3580).
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1
ip link add br0 type bridge stp_state 0 vlan_filtering 1 2>/dev/null
ip link set br0 address 02:00:00:00:0b:01
for i in eth1 eth2; do ip link set $i mtu 1500; ip link set $i master br0; ip link set $i up; done
ip link set br0 up
bridge vlan add dev eth1 vid 10; bridge vlan add dev eth1 vid 30
ip addr add 10.60.1.2/24 dev br0
ip route replace default via 10.60.1.1
mkdir -p /etc/hostapd /var/log
# The RADIUS shared secret is a lab-only test value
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
own_ip_addr=10.60.1.2
nas_identifier=sw1
auth_server_addr=127.0.0.1
auth_server_port=1812
auth_server_shared_secret=sw1-local-secret
CONF
# hostapd authenticates; this script opens the port in the VLAN the Accept names, and closes it again.
# hostapd's wired driver reads the VLAN but can't make VLAN interfaces of its own (a switch's 802.1X does this
# itself), so the script takes Tunnel-Private-Group-Id from the last Access-Accept in hostapd's log (-dd prints
# every attribute) and sets the port's VLAN with `bridge vlan`.
cat > /etc/hostapd/port-auth.sh <<'SH'
#!/bin/sh
# Called by hostapd_cli -a with: <interface> <event> <MAC address>
hex=$(awk '/RADIUS message: code=2 \(Access-Accept\)/ {v = ""; a = 1; next}
           /RADIUS message: code=/ {a = 0}
           a && /Attribute 81 \(Tunnel-Private-Group-Id\)/ {getline; sub(/.*Value: /, ""); v = $0}
           END {print v}' /var/log/hostapd.log)
v=$(printf "$(echo "$hex" | sed 's/../\\x&/g')")
echo "$(date +%T) $* vlan=${v:-none}" >> /var/log/port-auth.log
case "$2" in
  AP-STA-CONNECTED|CTRL-EVENT-EAP-SUCCESS2)   # a new login, or a re-authentication of a port already open
    bridge vlan del dev "$1" vid 1-4094 2>/dev/null
    if [ -n "$v" ]; then
      bridge vlan add dev "$1" vid "$v" pvid untagged
      bridge fdb replace "$3" dev "$1" master static vlan "$v"
    fi ;;
  AP-STA-DISCONNECTED)
    for f in $(bridge fdb show dev "$1" | awk -v m="$3" '$1 == m && /static/ {for (i = 1; i <= NF; i++) if ($i == "vlan") print $(i+1)}'); do
      bridge fdb del "$3" dev "$1" master vlan "$f" 2>/dev/null
    done
    bridge vlan del dev "$1" vid 1-4094 2>/dev/null ;;
esac
SH
chmod +x /etc/hostapd/port-auth.sh
# radius-probe: one Access-Request with sw1's shared secret, with or without a Message-Authenticator (lab tool)
cat > /usr/local/bin/radius-probe <<'PY'
#!/usr/bin/env python3
"""radius-probe SERVER USER PASSWORD [--no-ma]: send one RADIUS Access-Request (PAP, RFC 2865) from sw1 with its
shared secret and print the answer. Normally it carries a Message-Authenticator (RFC 3579: HMAC-MD5 over the whole
packet); --no-ma leaves it out, as an old client does, and as a forged request would (BlastRADIUS, CVE-2024-3596)."""
import hashlib, hmac, os, socket, struct, sys
a = [x for x in sys.argv[1:] if not x.startswith("--")]
server, user, password = a[0], a[1], a[2]
secret = b"sw1-lab-secret"
auth = os.urandom(16); ident = os.urandom(1)[0]
def attr(t, v): return bytes([t, len(v) + 2]) + v
pw = password.encode(); pw += b"\0" * (-len(pw) % 16); enc = b""; prev = auth
for i in range(0, len(pw), 16):
    b = hashlib.md5(secret + prev).digest(); c = bytes(x ^ y for x, y in zip(pw[i:i + 16], b)); enc += c; prev = c
attrs = attr(1, user.encode()) + attr(2, enc) + attr(4, socket.inet_aton("10.60.1.2")) + attr(32, b"sw1")
ma = "--no-ma" not in sys.argv
if ma: attrs = attr(80, b"\0" * 16) + attrs
pkt = struct.pack("!BBH", 1, ident, 20 + len(attrs)) + auth + attrs
if ma:
    m = hmac.new(secret, pkt, hashlib.md5).digest(); pkt = pkt[:22] + m + pkt[38:]
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.settimeout(3)
s.sendto(pkt, (server, 1812))
how = "with" if ma else "without"
try:
    r, _ = s.recvfrom(4096)
except socket.timeout:
    print(f"{server}: no answer in 3 s (request {how} Message-Authenticator)"); sys.exit(0)
names = {2: "Access-Accept", 3: "Access-Reject", 11: "Access-Challenge"}
print(f"{server}: {names.get(r[0], r[0])} (request {how} Message-Authenticator)")
PY
chmod 755 /usr/local/bin/radius-probe
# --- the RadSec proxy (hostapd -> 127.0.0.1 -> TLS to radius1, radius2)
# on 127.0.0.1 and forwards them to radius1, then radius2, on TCP 2083 with sw1's client certificate
R=/etc/raddb
install -d -m 750 $R/certs/lab
for i in $(seq 120); do   # up to 4 minutes (r1 must route to ldap1 first)
  [ $((i % 15)) -eq 0 ] && echo "sw1: waiting for its certificate from ldap1 ($((i * 2)) s)"
  curl -fs -o $R/certs/lab/ca.crt http://ldap1:8001/sw1/ca.crt && \
  curl -fs -o $R/certs/lab/sw1.crt http://ldap1:8001/sw1/sw1.harbor.test.crt && \
  curl -fs -o $R/certs/lab/sw1.key http://ldap1:8001/sw1/sw1.harbor.test.key && break
  sleep 2
done
chown -R root:radius $R/certs/lab; chmod 640 $R/certs/lab/sw1.key
rm -f $R/sites-enabled/* $R/mods-enabled/eap
cat > $R/clients.conf <<'CONF'
client hostapd {
	ipaddr = 127.0.0.1
	secret = sw1-local-secret
	require_message_authenticator = yes
}
CONF
cat > $R/proxy.conf <<'CONF'
proxy server {
	default_fallback = no
}
home_server radius1 {
	ipaddr = 10.60.0.11
	port = 2083
	type = auth
	proto = tcp
	secret = radsec
	status_check = none
	revive_interval = 10
	tls {
		private_key_file = ${certdir}/lab/sw1.key
		certificate_file = ${certdir}/lab/sw1.crt
		ca_file = ${certdir}/lab/ca.crt
		check_cert_cn = radius1.harbor.test
		# RadSec reads each reply into a buffer of this size; the default 1024 can't hold an Access-Challenge
		# that carries a full 1024-byte EAP-TTLS fragment, so the proxy would drop it
		fragment_size = 4096
	}
}
home_server radius2 {
	ipaddr = 10.60.0.12
	port = 2083
	type = auth
	proto = tcp
	secret = radsec
	status_check = none
	revive_interval = 10
	tls {
		private_key_file = ${certdir}/lab/sw1.key
		certificate_file = ${certdir}/lab/sw1.crt
		ca_file = ${certdir}/lab/ca.crt
		check_cert_cn = radius2.harbor.test
		fragment_size = 4096
	}
}
home_server_pool radsec {
	type = fail-over
	home_server = radius1
	home_server = radius2
}
realm radsec {
	auth_pool = radsec
}
CONF
cat > $R/sites-enabled/radsec-proxy <<'CONF'
server radsec-proxy {
	listen {
		ipaddr = 127.0.0.1
		port = 1812
		type = auth
	}
	authorize {
		update control {
			&Proxy-To-Realm := radsec
		}
	}
	authenticate {
	}
}
CONF
mkdir -p /var/log/radius; chown radius:radius /var/log/radius
# start the proxy once radius1 takes RadSec, so it doesn't begin by marking its servers dead (up to 4 minutes)
for i in $(seq 120); do
  timeout 2 bash -c '</dev/tcp/10.60.0.11/2083' 2>/dev/null && break
  [ $((i % 15)) -eq 0 ] && echo "sw1: waiting for radius1's RadSec port ($((i * 2)) s)"
  sleep 2
done
pkill radiusd; for i in $(seq 50); do pgrep -x radiusd >/dev/null || break; sleep 0.2; done; radiusd -l /var/log/radius/radius.log
# pc1 is handed out with the office CA already installed: until it says so (one connection to port 8002), its
# port is open in VLAN 10 for that; then the port is locked (only an authorized MAC passes) and hostapd starts
bridge vlan del dev eth2 vid 1; bridge vlan add dev eth2 vid 10 pvid untagged
( timeout 180 nc -l -p 8002 >/dev/null 2>&1
  bridge vlan del dev eth2 vid 1-4094 2>/dev/null
  bridge link set dev eth2 learning off locked on
  hostapd -dd /etc/hostapd/sw1.conf > /var/log/hostapd.log 2>&1 &
  sleep 1; hostapd_cli -B -i eth2 -a /etc/hostapd/port-auth.sh ) >/dev/null 2>&1 &
true
