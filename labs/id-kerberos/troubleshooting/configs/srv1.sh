# srv1: an application server with OpenSSH. alice and bob have local accounts with no password ("*"): they
# sign in with Kerberos tickets: srv1 has its host key and sshd accepts GSSAPI.
# lab plumbing: this node's own name files. Names come from ns1's DNS (zone harbor.test): Kerberos builds a
# service's principal from its DNS name, so the realm needs real forward and reverse records (series names: off).
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
printf 'srv1\n' > /etc/hostname; hostname srv1
printf '127.0.0.1\tlocalhost\n::1\tlocalhost ip6-localhost ip6-loopback\n' > /etc/hosts
printf 'nameserver 10.30.0.2\nsearch harbor.test\n' > /etc/resolv.conf
ip link set eth1 mtu 1500
ip addr add 10.30.0.21/24 dev eth1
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
for u in alice bob; do id $u >/dev/null 2>&1 || useradd -m -s /bin/bash $u; usermod -p '*' $u; done
systemctl enable --now ssh >/dev/null 2>&1
# wait for kdc1's kadmind (the nodes start together)
for i in $(seq 90); do kadmin -p alice/admin -w Admin-2026 -q "getprinc alice" >/dev/null 2>&1 && break; sleep 2; done
kadmin -p alice/admin -w Admin-2026 -q "ktadd -k /etc/krb5.keytab host/srv1.harbor.test" >/dev/null 2>&1
kadmin -p alice/admin -w Admin-2026 -q "cpw -randkey host/srv1.harbor.test" >/dev/null 2>&1
chmod 600 /etc/krb5.keytab
printf 'GSSAPIAuthentication yes\nGSSAPICleanupCredentials yes\n' > /etc/ssh/sshd_config.d/kerberos.conf
systemctl restart ssh
true
