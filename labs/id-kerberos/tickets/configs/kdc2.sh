# kdc2: the second Key Distribution Center. MIT krb5-kdc and kpropd are installed and off; it holds no
# database until lab krb-tickets-replica makes it a replica of kdc1.
# lab plumbing: this node's own name files. Names come from ns1's DNS (zone harbor.test): Kerberos builds a
# service's principal from its DNS name, so the realm needs real forward and reverse records (series names: off).
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
printf 'kdc2\n' > /etc/hostname; hostname kdc2
printf '127.0.0.1\tlocalhost\n::1\tlocalhost ip6-localhost ip6-loopback\n' > /etc/hosts
printf 'nameserver 10.30.0.2\nsearch harbor.test\n' > /etc/resolv.conf
ip link set eth1 mtu 1500
ip addr add 10.30.0.12/24 dev eth1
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
true
