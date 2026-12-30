# ns1: the authoritative server for pyite.lab, on BIND 9.20. The zone is not signed yet.
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip link set eth1 mtu 1500
ip addr add 10.0.0.4/24 dev eth1
ip route add 10.0.1.0/24 via 10.0.0.1
ip route add 192.168.1.0/24 via 10.0.0.1
mkdir -p /var/bind/keys /run/named
cat > /etc/bind/named.conf <<'CONF'
options {
  directory "/var/bind";
  listen-on { 10.0.0.4; 127.0.0.1; };
  listen-on-v6 { none; };
  recursion no;               // authoritative only: it answers for its own zones and nothing else
  dnssec-validation no;       // so it has nothing to validate
  pid-file "/run/named/named.pid";
  notify no;
  allow-transfer { 127.0.0.1; };  // only ns1 itself, for the lab's checks: since BIND 9.20 the default is none (#2798)
  dnssec-loadkeys-interval 1;  // lab timer: BIND's key manager looks at its keys every minute (default 60)
};
logging {
  channel lab { file "/var/log/named.log"; print-time yes; severity info; };
  category default { lab; };
  category dnssec { lab; };
};
controls { inet 127.0.0.1 allow { 127.0.0.1; } keys { "rndc-key"; }; };
include "/etc/bind/rndc.key";
include "/etc/bind/policy.conf";   // DNSSEC policies (empty to start with)
include "/etc/bind/zones.conf";    // the zones this server answers for
CONF
: > /etc/bind/policy.conf
cat > /etc/bind/zones.conf <<'CONF'
zone "pyite.lab" { type primary; file "/var/bind/pyite.lab.zone"; };
CONF
cat > /var/bind/pyite.lab.zone <<'ZONE'
$TTL 60
@      SOA  ns1.pyite.lab. admin.pyite.lab. 1 3600 600 86400 60
@      NS   ns1
ns1    A    10.0.0.4
www    A    10.0.0.80
ZONE
rndc-confgen -a -c /etc/bind/rndc.key >/dev/null 2>&1
chown named /etc/bind/rndc.key
touch /var/log/named.log
chown -R named /var/bind /run/named /var/log/named.log
named -u named -c /etc/bind/named.conf
