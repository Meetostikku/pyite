# ns1: BIND (named), authoritative for lab.example (prod) and stg.lab.example (staging). It accepts dynamic updates
# (RFC 2136) signed with the TSIG key "tofu": the API OpenTofu's DNS provider uses. A test key for this lab only.
# Every update it applies is logged to /var/log/named/update.log.
ip addr add 192.168.0.53/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up
ip -6 route del default dev eth0 2>/dev/null
mkdir -p /var/bind/dyn /var/run/named /var/log/named
cat > /etc/bind/named.conf <<'CONF'
key "tofu" {
  algorithm hmac-sha256;
  secret "Lp3h9m0bJ8x2yQpZ1v6Gk4TnR7sWc5aEfD0uYiHoKqM=";
};
options {
  directory "/var/bind";
  listen-on { 192.168.0.53; };
  listen-on-v6 { none; };
  recursion no;
  allow-transfer { 192.168.0.0/24; };
  pid-file "/var/run/named/named.pid";
};
logging {
  channel updates { file "/var/log/named/update.log"; print-time yes; };
  category update { updates; };
};
zone "lab.example" {
  type primary;
  file "/var/bind/dyn/lab.example.zone";
  update-policy { grant tofu zonesub ANY; };
};
zone "stg.lab.example" {
  type primary;
  file "/var/bind/dyn/stg.lab.example.zone";
  update-policy { grant tofu zonesub ANY; };
};
CONF
cat > /var/bind/dyn/lab.example.zone <<'ZONE'
$TTL 300
@           IN SOA ns1.lab.example. hostmaster.lab.example. 1 3600 600 86400 300
@           IN NS  ns1.lab.example.
ns1         IN A   192.168.0.53
ZONE
cat > /var/bind/dyn/stg.lab.example.zone <<'ZONE'
$TTL 300
@           IN SOA ns1.lab.example. hostmaster.lab.example. 1 3600 600 86400 300
@           IN NS  ns1.lab.example.
ZONE
chown -R named:named /var/bind/dyn /var/run/named /var/log/named
named -u named -c /etc/bind/named.conf
