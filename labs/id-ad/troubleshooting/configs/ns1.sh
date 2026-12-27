# ns1: the name server outside the domain (BIND: zone harbor.test, the office's public names such as www).
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
printf 'ns1\n' > /etc/hostname; hostname ns1
printf '127.0.0.1\tlocalhost\n::1\tlocalhost ip6-localhost ip6-loopback\n10.40.0.2\tns1.harbor.test ns1\n' > /etc/hosts
printf 'nameserver 127.0.0.1\n' > /etc/resolv.conf
ip link set eth1 mtu 1500
ip addr add 10.40.0.2/24 dev eth1
# harbor.test: the names the office publishes for everyone. The domain's own zone, ad.harbor.test, lives on the
# DCs and is not here: AD DNS and the names the outside world sees are kept apart (lab ad-domain-dns).
cat > /etc/bind/named.conf.options <<'CONF'
options {
    directory "/var/cache/bind";
    listen-on { 10.40.0.2; 127.0.0.1; };
    listen-on-v6 { none; };
    recursion no;
    allow-transfer { none; };
};
CONF
cat > /etc/bind/named.conf.local <<'CONF'
zone "harbor.test" { type primary; file "/etc/bind/db.harbor.test"; };
CONF
cat > /etc/bind/db.harbor.test <<'CONF'
$TTL 300
@   IN SOA ns1.harbor.test. hostmaster.harbor.test. ( 1 3600 600 86400 300 )
    IN NS  ns1.harbor.test.
ns1 IN A   10.40.0.2
www IN A   10.40.0.2
CONF
systemctl enable --now named >/dev/null 2>&1
