# tld: the authoritative server for the top-level domain lab., on BIND 9.18. It delegates pyite.lab to
# ns1. The zone is not signed yet.
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip link set eth1 mtu 1500
ip addr add 10.0.0.3/24 dev eth1
ip route add 10.0.1.0/24 via 10.0.0.1
ip route add 192.168.1.0/24 via 10.0.0.1
mkdir -p /var/bind/keys /run/named
cat > /etc/bind/named.conf <<'CONF'
options {
  directory "/var/bind";
  listen-on { 10.0.0.3; 127.0.0.1; };
  listen-on-v6 { none; };
  recursion no;
  dnssec-validation no;
  pid-file "/run/named/named.pid";
  notify no;
  dnssec-loadkeys-interval 1;  // lab timer: BIND's key manager looks at its keys every minute (default 60)
};
logging {
  channel lab { file "/var/log/named.log"; print-time yes; severity info; };
  category default { lab; };
  category dnssec { lab; };
};
controls { inet 127.0.0.1 allow { 127.0.0.1; } keys { "rndc-key"; }; };
include "/etc/bind/rndc.key";
include "/etc/bind/policy.conf";
include "/etc/bind/zones.conf";
CONF
: > /etc/bind/policy.conf
cat > /etc/bind/zones.conf <<'CONF'
zone "lab" { type primary; file "/var/bind/lab.zone"; };
CONF
cat > /var/bind/lab.zone <<'ZONE'
$TTL 60
@               SOA  ns.tld.lab. admin.tld.lab. 1 3600 600 86400 60
@               NS   ns.tld.lab.
ns.tld          A    10.0.0.3
a.root          A    10.0.0.2
; delegation: pyite.lab. is answered by ns1.pyite.lab.
pyite           NS   ns1.pyite.lab.
ns1.pyite       A    10.0.0.4
ZONE
rndc-confgen -a -c /etc/bind/rndc.key >/dev/null 2>&1
chown named /etc/bind/rndc.key
touch /var/log/named.log
chown -R named /var/bind /run/named /var/log/named.log
named -u named -c /etc/bind/named.conf
# cds-sync CHILD SERVER: the lab's stand-in for a registry that reads a child's CDS records (RFC 7344,
# RFC 8078) and updates the DS it publishes for the child. Run it by hand; real parents poll on a timer.
cat > /usr/local/bin/cds-sync <<'SCRIPT'
#!/bin/sh
child=${1:-pyite.lab}; srv=${2:-10.0.0.4}; zone=/var/bind/lab.zone
# 1. the DS published now is what we already trust for the child: make it delv's trust anchor
dig +norec +noall +answer "$child" DS @127.0.0.1 | awk 'BEGIN {print "trust-anchors {"}
  {d=""; for (i=8; i<=NF; i++) d=d $i; printf "  %s static-ds %s %s %s \"%s\";\n", $1, $5, $6, $7, d}
  END {print "};"}' > /tmp/cds-anchor
# 2. fetch the child's CDS from its own server and accept it only if a key that DS trusts signed it
out=$(timeout 15 delv @"$srv" -a /tmp/cds-anchor +root="$child" "$child" CDS 2>&1)
if ! echo "$out" | grep -q '^; fully validated'; then
  echo "cds-sync: the CDS for $child does not validate from the current DS; nothing changed"; echo "$out" | head -3; exit 1
fi
new=$(echo "$out" | awk '$4 == "CDS" {d=""; for (i=8; i<=NF; i++) d=d $i; print $5, $6, $7, d}')
[ -n "$new" ] || { echo "cds-sync: $child publishes no CDS; nothing changed"; exit 1; }
old=$(dig +norec +short "$child" DS @127.0.0.1 | awk '{d=""; for (i=4; i<=NF; i++) d=d $i; print $1, $2, $3, d}')
if [ "$(echo "$new" | tr a-f A-F | sort)" = "$(echo "$old" | tr a-f A-F | sort)" ]; then
  echo "cds-sync: the DS for $child already matches its CDS"; exit 0
fi
# 3. replace the child's DS lines in the unsigned zone, raise the serial, and let BIND sign it again
sed -i "/^$child\.[[:space:]].*DS/d" "$zone"
echo "$new" | while read -r tag alg dt dig; do
  [ "$tag $alg $dt" = "0 0 0" ] && continue     # a delete request (RFC 8078 section 4): leave no DS
  echo "$child. IN DS $tag $alg $dt $dig" >> "$zone"
done
awk '$2 == "SOA" && !done {$5 = $5 + 1; done = 1} {print}' "$zone" > "$zone.new" && mv "$zone.new" "$zone"
chown named "$zone"
rndc reload lab >/dev/null
echo "cds-sync: DS for $child was: $old"
echo "cds-sync: DS for $child now: $new"
SCRIPT
chmod +x /usr/local/bin/cds-sync
