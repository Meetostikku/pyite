# ws1: alice's workstation. krb5-user (kinit, klist, kvno, kdestroy), OpenSSH and curl ask for tickets from here.
# lab plumbing: this node's own name files. Names come from ns1's DNS (zone harbor.test): Kerberos builds a
# service's principal from its DNS name, so the realm needs real forward and reverse records (series names: off).
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
printf 'ws1\n' > /etc/hostname; hostname ws1
printf '127.0.0.1\tlocalhost\n::1\tlocalhost ip6-localhost ip6-loopback\n' > /etc/hosts
printf 'nameserver 10.30.0.2\nsearch harbor.test\n' > /etc/resolv.conf
ip link set eth1 mtu 1500
ip addr add 10.30.0.31/24 dev eth1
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
# time: ws1 was set up without a time source (chrony is installed and off). Lab krb-tickets-time-dns sets it up.
for u in alice bob; do id $u >/dev/null 2>&1 || useradd -m -s /bin/bash $u; done
mkdir -p /root/answers
true
