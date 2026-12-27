# kdc1: the realm's Key Distribution Center. The realm HARBOR.TEST is running, with the people, the
# administrator and the service principals, as the krb-tickets labs built them.
# lab plumbing: this node's own name files. Names come from ns1's DNS (zone harbor.test): Kerberos builds a
# service's principal from its DNS name, so the realm needs real forward and reverse records (series names: off).
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
printf 'kdc1\n' > /etc/hostname; hostname kdc1
printf '127.0.0.1\tlocalhost\n::1\tlocalhost ip6-localhost ip6-loopback\n' > /etc/hosts
printf 'nameserver 10.30.0.2\nsearch harbor.test\n' > /etc/resolv.conf
ip link set eth1 mtu 1500
ip addr add 10.30.0.11/24 dev eth1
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
# the realm (lab krb-tickets-realm builds the same one by hand)
cat > /etc/krb5kdc/kdc.conf <<'CONF'
[kdcdefaults]
    kdc_listen = 88
    kdc_tcp_listen = 88

[realms]
    HARBOR.TEST = {
        database_name = /var/lib/krb5kdc/principal
        key_stash_file = /etc/krb5kdc/stash
        acl_file = /etc/krb5kdc/kadm5.acl
        max_life = 10h 0m 0s
        max_renewable_life = 7d 0h 0m 0s
        supported_enctypes = aes256-cts-hmac-sha1-96:normal aes128-cts-hmac-sha1-96:normal
        default_principal_flags = +preauth
    }
CONF
printf '*/admin@HARBOR.TEST *\n' > /etc/krb5kdc/kadm5.acl
kdb5_util create -s -r HARBOR.TEST -P Master-2026 >/dev/null
for p in alice:Alice-2026 bob:Bob-2026 alice/admin:Admin-2026; do kadmin.local -q "addprinc -pw ${p#*:} ${p%%:*}" >/dev/null 2>&1; done
kadmin.local -q "addprinc -randkey host/srv1.harbor.test" >/dev/null 2>&1
kadmin.local -q "addprinc -randkey HTTP/web1.harbor.test" >/dev/null 2>&1
kadmin.local -q "modprinc -expire 2026-12-01 bob" >/dev/null 2>&1
systemctl enable --now krb5-kdc krb5-admin-server >/dev/null 2>&1
# kdc1's host firewall (nftables), once the office's servers have joined: web1 has written its HTTP key (kvno 2)
for i in $(seq 120); do kadmin.local -q "getprinc HTTP/web1.harbor.test" 2>/dev/null | grep -q "^Key: vno 2," && break; sleep 2; done
nft -f - <<'NFT'
table inet harbor {
    chain input {
        type filter hook input priority 0; policy accept;
        tcp dport 749 ip saddr != 10.30.0.0/24 drop
        ip saddr 10.30.0.22 udp dport 88 reject
        ip saddr 10.30.0.22 tcp dport 88 reject with tcp reset
    }
}
NFT
true
