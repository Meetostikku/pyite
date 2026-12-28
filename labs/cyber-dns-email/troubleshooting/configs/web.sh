# web: the web team's server. It serves the shop, www.shop.pyite.lab (its page says "hello from web"),
# and the shop's own zone, shop.pyite.lab, on BIND 9.18, signed with a dnssec-policy (a KSK and a ZSK,
# algorithm 13). pyite.lab on ns1 delegates shop.pyite.lab to it.
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip link set eth1 mtu 1500
ip addr add 10.0.0.80/24 dev eth1
printf "nameserver 10.0.0.53\n" > /etc/resolv.conf
mkdir -p /var/bind/keys /run/named
cat > /etc/bind/named.conf <<'CONF'
options {
  directory "/var/bind";
  listen-on { 10.0.0.80; 127.0.0.1; };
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
dnssec-policy "shop" {
  keys {
    ksk lifetime unlimited algorithm ecdsap256sha256;
    zsk lifetime unlimited algorithm ecdsap256sha256;
  };
  nsec3param iterations 0 optout no salt-length 0;
  // lab timers (dnsmail-dnssec-rollover explains each): minutes where a real zone uses hours or days
  dnskey-ttl 60;
  max-zone-ttl 60;
  zone-propagation-delay 5;
  publish-safety 10;
  retire-safety 10;
  parent-ds-ttl 60;
  parent-propagation-delay 10;
};
zone "shop.pyite.lab" {
  type primary;
  file "/var/bind/shop.pyite.lab.zone";
  dnssec-policy "shop";
  inline-signing yes;
  key-directory "/var/bind/keys";
};
CONF
cat > /var/bind/shop.pyite.lab.zone <<'ZONE'
$TTL 60
@      SOA  ns.shop.pyite.lab. webteam.pyite.lab. 7 3600 600 86400 60
@      NS   ns
ns     A    10.0.0.80
@      A    10.0.0.80
www    A    10.0.0.80
ZONE
rndc-confgen -a -c /etc/bind/rndc.key >/dev/null 2>&1
chown named /etc/bind/rndc.key
touch /var/log/named.log
chown -R named /var/bind /run/named /var/log/named.log
named -u named -c /etc/bind/named.conf
