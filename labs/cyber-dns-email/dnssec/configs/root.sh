# root: the lab's root zone on NSD, signed offline with ldns, as a root operator signs in a key ceremony.
# NSD only serves a zone; signing is a separate step (ldns-keygen, ldns-signzone).
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip link set eth1 mtu 1500
ip addr add 10.0.0.2/24 dev eth1
ip route add 10.0.1.0/24 via 10.0.0.1
ip route add 192.168.1.0/24 via 10.0.0.1
mkdir -p /etc/nsd/keys
cat > /etc/nsd/nsd.conf <<'CONF'
server:
  ip-address: 10.0.0.2
  zonesdir: /etc/nsd
  pidfile: /run/nsd.pid
  username: ""
  database: ""
  verbosity: 1
remote-control:
  control-enable: yes
  control-interface: /run/nsd.ctl
zone:
  name: "."
  zonefile: root.zone.signed
CONF
cat > /etc/nsd/root.zone <<'ZONE'
$TTL 3600
.                     SOA  a.root.lab. admin.root.lab. 1 3600 600 86400 300
.                     NS   a.root.lab.
a.root.lab.           A    10.0.0.2
; delegation: who to ask about lab.
lab.                  NS   ns.tld.lab.
ns.tld.lab.           A    10.0.0.3
ZONE
# the root's two keys, RSA/SHA-256 (algorithm 8) as the real root uses: a key-signing key (flag 257)
# and a zone-signing key (flag 256)
cd /etc/nsd/keys
ksk=$(ldns-keygen -a RSASHA256 -b 2048 -k .)
zsk=$(ldns-keygen -a RSASHA256 -b 2048 .)
ln -sf "$ksk.key" ksk.key; ln -sf "$ksk.private" ksk.private
ln -sf "$zsk.key" zsk.key; ln -sf "$zsk.private" zsk.private
cd /etc/nsd
# root-sign: sign root.zone with both keys, signatures valid from an hour ago for 30 days, and reload NSD.
# root-sign --stopped-signer signs as if the last signing ran 31 days ago: every signature has expired.
cat > /usr/local/bin/root-sign <<'SCRIPT'
#!/bin/sh
cd /etc/nsd || exit 1
now=$(date +%s); start=$((now - 3600)); end=$((now + 30*86400))
[ "$1" = "--stopped-signer" ] && { start=$((now - 31*86400)); end=$((now - 86400)); }
ldns-signzone -o . -i $start -e $end -f root.zone.signed root.zone \
  keys/$(readlink keys/ksk.key | sed 's/\.key$//') keys/$(readlink keys/zsk.key | sed 's/\.key$//') || exit 1
[ -f /run/nsd.pid ] && nsd-control -c /etc/nsd/nsd.conf reload . >/dev/null
echo "root zone signed: $(awk '$4 == "RRSIG"' root.zone.signed | wc -l) signatures, valid until $(date -u -d @$end '+%F %T') UTC"
SCRIPT
chmod +x /usr/local/bin/root-sign
root-sign
nsd -c /etc/nsd/nsd.conf
# the lab's stand-in for IANA's trust anchor page: the root key-signing key's DS, on root's web page
mkdir -p /srv
ldns-key2ds -n -2 keys/ksk.key > /srv/root-anchors.txt
