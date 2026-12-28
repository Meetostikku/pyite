# kdc3: the partner company's machine, in its own DNS domain partner.test. MIT krb5-kdc is installed and off: the
# realm PARTNER.TEST doesn't exist until lab krb-tickets-crossrealm creates it. OpenSSH takes Kerberos sign-ins.
# lab plumbing: this node's own name files. Names come from ns1's DNS (zones harbor.test and partner.test):
# Kerberos builds a service's principal from its DNS name, so the realms need real forward and reverse records.
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
printf 'kdc3\n' > /etc/hostname; hostname kdc3
printf '127.0.0.1\tlocalhost\n::1\tlocalhost ip6-localhost ip6-loopback\n' > /etc/hosts
printf 'nameserver 10.30.0.2\nsearch partner.test\n' > /etc/resolv.conf
ip link set eth1 mtu 1500
ip addr add 10.30.0.13/24 dev eth1
# the partner's own Kerberos client settings (krb5.conf(5)): its realm is PARTNER.TEST
cat > /etc/krb5.conf <<'CONF'
[libdefaults]
    default_realm = PARTNER.TEST
    dns_lookup_kdc = false
    dns_lookup_realm = false

[realms]
    PARTNER.TEST = {
        kdc = kdc3.partner.test
        admin_server = kdc3.partner.test
    }

[domain_realm]
    .partner.test = PARTNER.TEST
    partner.test = PARTNER.TEST
CONF
# time: chrony asks ns1. chronyd runs with -x (/etc/default/chrony): it measures and reports the offset but never
# steers the clock, which every container shares with the VM (chronyd(8)). On a real server, drop the -x.
printf 'server ns1.harbor.test iburst\ndriftfile /var/lib/chrony/chrony.drift\n' > /etc/chrony/chrony.conf
systemctl enable --now chrony.service >/dev/null 2>&1
# guest: the account the partner keeps for visitors, with no password ("*"); a .k5login decides who may use it
id guest >/dev/null 2>&1 || useradd -m -s /bin/bash guest; usermod -p '*' guest
printf 'GSSAPIAuthentication yes\nGSSAPICleanupCredentials yes\n' > /etc/ssh/sshd_config.d/kerberos.conf
systemctl enable --now ssh >/dev/null 2>&1
true
