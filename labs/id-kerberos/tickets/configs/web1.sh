# web1: the office's intranet on Apache (installed, off). Lab krb-tickets-web turns on Kerberos sign-in for it.
# lab plumbing: this node's own name files. Names come from ns1's DNS (zone harbor.test): Kerberos builds a
# service's principal from its DNS name, so the realm needs real forward and reverse records (series names: off).
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
printf 'web1\n' > /etc/hostname; hostname web1
printf '127.0.0.1\tlocalhost\n::1\tlocalhost ip6-localhost ip6-loopback\n' > /etc/hosts
printf 'nameserver 10.30.0.2\nsearch harbor.test\n' > /etc/resolv.conf
ip link set eth1 mtu 1500
ip addr add 10.30.0.22/24 dev eth1
# the office's Kerberos client settings, as every Harbor machine gets them (krb5.conf(5))
cat > /etc/krb5.conf <<'CONF'
[libdefaults]
    default_realm = HARBOR.TEST
    dns_lookup_kdc = false
    dns_lookup_realm = false

[realms]
    HARBOR.TEST = {
        kdc = kdc1.harbor.test
        admin_server = kdc1.harbor.test
    }

[domain_realm]
    .harbor.test = HARBOR.TEST
    harbor.test = HARBOR.TEST
CONF
# time: chrony asks ns1. chronyd runs with -x (/etc/default/chrony): it measures and reports the offset but never
# steers the clock, which every container shares with the VM (chronyd(8)). On a real server, drop the -x.
printf 'server ns1.harbor.test iburst\ndriftfile /var/lib/chrony/chrony.drift\n' > /etc/chrony/chrony.conf
systemctl enable --now chrony.service >/dev/null 2>&1
mkdir -p /var/www/intranet
printf '<h1>Harbor intranet</h1>\n<p>Signed in as %s.</p>\n' '<!--#echo var="REMOTE_USER" -->' > /var/www/intranet/index.shtml
true
