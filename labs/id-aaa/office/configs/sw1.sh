# sw1: the desk switch, a Linux bridge with VLANs. eth1 is the uplink to r1 (management untagged, desk VLANs 10
# and 30 tagged), eth2 is pc1's desk port. hostapd is its 802.1X authenticator, asking radius1 (RADIUS over UDP).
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
auth_server_addr=10.60.0.11
auth_server_port=1812
auth_server_shared_secret=sw1-lab-secret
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
# pc1 is handed out with the office CA already installed: until it says so (one connection to port 8002), its
# port is open in VLAN 10 for that; then the port is locked (only an authorized MAC passes) and hostapd starts
bridge vlan del dev eth2 vid 1; bridge vlan add dev eth2 vid 10 pvid untagged
( timeout 180 nc -l -p 8002 >/dev/null 2>&1
  bridge vlan del dev eth2 vid 1-4094 2>/dev/null
  bridge link set dev eth2 learning off locked on
  hostapd -dd /etc/hostapd/sw1.conf > /var/log/hostapd.log 2>&1 &
  sleep 1; hostapd_cli -B -i eth2 -a /etc/hostapd/port-auth.sh ) >/dev/null 2>&1 &
true
