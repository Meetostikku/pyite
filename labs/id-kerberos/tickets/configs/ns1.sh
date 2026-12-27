# ns1: the office's name server (BIND: zone harbor.test and its reverse zone) and time server (chrony).
# lab plumbing: this node's own name files. Names come from ns1's DNS (zone harbor.test): Kerberos builds a
# service's principal from its DNS name, so the realm needs real forward and reverse records (series names: off).
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
printf 'ns1\n' > /etc/hostname; hostname ns1
printf '127.0.0.1\tlocalhost\n::1\tlocalhost ip6-localhost ip6-loopback\n' > /etc/hosts
printf 'nameserver 10.30.0.2\nsearch harbor.test\n' > /etc/resolv.conf
ip link set eth1 mtu 1500
ip addr add 10.30.0.2/24 dev eth1
printf 'nameserver 127.0.0.1\nsearch harbor.test\n' > /etc/resolv.conf
cat > /etc/bind/named.conf.local <<'CONF'
zone "harbor.test" { type primary; file "/etc/bind/db.harbor.test"; };
zone "partner.test" { type primary; file "/etc/bind/db.partner.test"; };
zone "0.30.10.in-addr.arpa" { type primary; file "/etc/bind/db.10.30.0"; };
CONF
cat > /etc/bind/named.conf.options <<'CONF'
options {
    directory "/var/cache/bind";
    recursion no;          // the lab has no Internet: ns1 answers for its own zones only
    listen-on { 10.30.0.2; 127.0.0.1; };
    listen-on-v6 { none; };
    dnssec-validation no;
};
CONF
cat > /etc/bind/db.harbor.test <<'ZONE'
$TTL 300
@       IN SOA ns1.harbor.test. hostmaster.harbor.test. ( 1 3600 600 86400 300 )
        IN NS  ns1.harbor.test.
ns1     IN A   10.30.0.2
kdc1    IN A   10.30.0.11
kdc2    IN A   10.30.0.12
srv1    IN A   10.30.0.21
web1    IN A   10.30.0.22
ws1     IN A   10.30.0.31
; the realm's KDC, for clients that look it up in DNS (RFC 4120 §7.2.3)
_kerberos._udp IN SRV 0 0 88 kdc1.harbor.test.
_kerberos._tcp IN SRV 0 0 88 kdc1.harbor.test.
ZONE
# the partner company's names, served here too in the lab (krb-tickets-crossrealm); a real partner runs its own DNS
cat > /etc/bind/db.partner.test <<'ZONE'
$TTL 300
@       IN SOA ns1.harbor.test. hostmaster.harbor.test. ( 1 3600 600 86400 300 )
        IN NS  ns1.harbor.test.
kdc3    IN A   10.30.0.13
ZONE
cat > /etc/bind/db.10.30.0 <<'ZONE'
$TTL 300
@       IN SOA ns1.harbor.test. hostmaster.harbor.test. ( 1 3600 600 86400 300 )
        IN NS  ns1.harbor.test.
2       IN PTR ns1.harbor.test.
11      IN PTR kdc1.harbor.test.
12      IN PTR kdc2.harbor.test.
13      IN PTR kdc3.partner.test.
21      IN PTR srv1.harbor.test.
22      IN PTR web1.harbor.test.
31      IN PTR ws1.harbor.test.
ZONE
chown root:bind /etc/bind/db.* 2>/dev/null
systemctl enable --now named.service >/dev/null 2>&1
# time: ns1 has no upstream in the lab, so it serves its own clock as stratum 10 (chrony.conf(5), "local").
# chronyd runs with -x (/etc/default/chrony): it never steers the clock, which every container shares with the VM.
printf 'local stratum 10\nallow 10.30.0.0/24\ndriftfile /var/lib/chrony/chrony.drift\n' > /etc/chrony/chrony.conf
systemctl enable --now chrony.service >/dev/null 2>&1
true
