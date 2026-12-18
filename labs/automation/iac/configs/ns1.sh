# ns1: BIND (named), authoritative for lab.example. It accepts dynamic updates (RFC 2136) signed
# with the TSIG key "tofu": that is the API OpenTofu's DNS provider uses. A test key for this lab only.
ip addr add 192.168.0.53/24 dev eth1
ip -6 route del default dev eth0 2>/dev/null
cat > /etc/bind/named.conf <<'CONF'
key "tofu" {
  algorithm hmac-sha256;
  secret "fw0FAOVUFaG1hGEjPB1SYsLgJxPdmhgqAqGF8aJSOec=";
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
# The zone as it was before infrastructure as code: ns1 itself, and one record someone added by hand.
cat > /var/bind/dyn/lab.example.zone <<'ZONE'
$TTL 300
@           IN SOA ns1.lab.example. hostmaster.lab.example. 1 3600 600 86400 300
@           IN NS  ns1.lab.example.
ns1         IN A   192.168.0.53
controller  IN A   192.168.0.10
ZONE
chown -R named:named /var/bind/dyn /var/run/named
named -u named -c /etc/bind/named.conf
