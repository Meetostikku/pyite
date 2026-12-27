# ns1: BIND (named), authoritative for lab.example. It accepts dynamic updates (RFC 2136) signed
# with the TSIG key "tofu": that is the API OpenTofu's DNS provider uses. A test key for this lab only;
# the DNS team rotated it on Friday, Dec 18 (the secret below is the new one).
ip addr add 192.168.0.53/24 dev eth1
ip -6 route del default dev eth0 2>/dev/null
cat > /etc/bind/named.conf <<'CONF'
key "tofu" {
  algorithm hmac-sha256;
  secret "Fv2BCmfsQFcBuxozjW3/lNvlLGerSvlMblD9fjKe5hU=";
};
logging {
  channel to_file { file "/var/log/named.log" versions 2 size 5m; print-time yes; print-category yes; severity info; };
  category default { null; };
  category update { to_file; };
  category security { to_file; };
};
options {
  directory "/var/bind";
  listen-on { 192.168.0.53; };
  listen-on-v6 { none; };
  recursion no;
  allow-transfer { 192.168.0.0/24; };
  pid-file "/var/run/named/named.pid";
};
zone "lab.example" {
  type primary;
  file "/var/bind/dyn/lab.example.zone";
  update-policy { grant tofu zonesub ANY; };
};
CONF
mkdir -p /var/bind/dyn /var/run/named
# The zone as the team left it on Thursday: ns1, the controller, and the router records OpenTofu manages.
cat > /var/bind/dyn/lab.example.zone <<'ZONE'
$TTL 300
@           IN SOA ns1.lab.example. hostmaster.lab.example. 1 3600 600 86400 300
@           IN NS  ns1.lab.example.
ns1         IN A   192.168.0.53
controller  IN A   192.168.0.10
r1          IN A   10.255.0.1
r2          IN A   10.255.0.2
ZONE
touch /var/log/named.log
chown -R named:named /var/bind/dyn /var/run/named /var/log/named.log
named -u named -c /etc/bind/named.conf
